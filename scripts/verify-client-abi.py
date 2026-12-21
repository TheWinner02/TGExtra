"""Static prerequisites only; this does not execute an iOS app or certify it."""
import argparse
import hashlib
import importlib.util
import json
import plistlib
import struct
import sys
import zipfile
from pathlib import Path

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("macho_audit", Path(__file__).with_name("macho-audit.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

def response_info_matches(layout):
    if not layout: return False
    base = [("timestamp", {"Sd"}, 0),
            ("networkType", {"s5Int32V", "{Swift.Int32}"}, 8),
            ("duration", {"Sd"}, 16)]
    extended = base + [("transmissions", {"Si"}, 24),
                       ("answeredMessageId", {"s5Int64V", "{Swift.Int64}"}, 32),
                       ("chainedToMessageId", {"s5Int64V", "{Swift.Int64}"}, 40)]
    for fields, size in ((base, 24), (extended, 48)):
        if (layout["size"], layout["stride"], layout["alignment"]) != (size, size, 8): continue
        if len(layout["fields"]) != len(fields): continue
        if all(actual["name"] == name and actual["type"] in types and actual["offset"] == offset
               for actual, (name, types, offset) in zip(layout["fields"], fields)): return True
    return False

def verify(ipa, extended=False):
    checks = []
    def check(name, passed, detail=""):
        checks.append(dict(check=name, passed=bool(passed), detail=detail))
    with zipfile.ZipFile(ipa) as archive:
        info_name = next(n for n in archive.namelist()
                         if n.startswith("Payload/") and n.count("/") == 2 and n.endswith(".app/Info.plist"))
        info = plistlib.loads(archive.read(info_name))
        app = {k: info.get(k) for k in ("CFBundleIdentifier", "CFBundleShortVersionString",
                                      "CFBundleVersion", "MinimumOSVersion", "DTSDKName", "DTXcodeBuild")}
        images = {}
        for suffix in ("/TelegramCoreFramework", "/TelegramUIFramework", "/PostboxFramework", "/SwiftSignalKitFramework", "/MtProtoKitFramework"):
            name = next(n for n in archive.namelist() if n.endswith(suffix))
            image = module.MachO(archive.read(name), name)
            images[suffix[1:]] = image
            check(suffix + " decrypted", all(x["cryptid"] == 0 for x in image.encryption))
            check(suffix + " supported fixups", set(image.formats).issubset({2, 6}))
        core = images["TelegramCoreFramework"]
        ui = images["TelegramUIFramework"]
        postbox = images["PostboxFramework"]
        signal = images["SwiftSignalKitFramework"]
        mt = images["MtProtoKitFramework"]
        response_info = core.struct_layout("{TelegramCore.NetworkEngineResponseInfo}")
        fields = {f["type"]: f for f in core.fields}
        names = lambda type: [f["name"] for f in fields.get(type, {}).get("fields", [])]
        check("Network account identity", all(x in names("{TelegramCore.Network}") for x in ("context", "basePath", "datacenterId")))
        protocol = core.exports.get("$s12TelegramCore27NetworkEngineRequestServiceMp")
        tables = []
        if protocol:
            signature, methods = struct.unpack_from("<II", core.data, core.off(protocol + 12, 8))
            check("Class-bound single-method service", (signature, methods) == (1, 1))
            for image in images.values():
                for section in image.sections:
                    if section["name"] != "__swift5_proto": continue
                    for offset in range(section["off"], section["off"] + section["size"], 4):
                        relative = struct.unpack_from("<i", image.data, offset)[0]
                        address = section["va"] + offset - section["off"] + relative
                        try:
                            position = image.off(address, 16)
                            proto, type_ref, witness, flags = struct.unpack_from("<iiiI", image.data, position)
                            target = address + (proto & ~1)
                            # Only assert same-image references; its indirect
                            # pointer can be a chained rebase resolved statically.
                            if image is not core: continue
                            if proto & 1: target = image.pointer(target)
                            if target != protocol or flags != 0: continue
                            table = address + 8 + witness
                            if image.pointer(table) == address and image.pointer(table + 8): tables.append(table)
                        except ValueError: continue
            check("Patchable concrete service tables", len(tables) >= 1, str(len(tables)))
        else:
            check("New service protocol exported", False)
        for type, expected in (
            ("{TelegramCore.NetworkEngineResponse}", ["result", "info"]),
            ("{TelegramCore.NetworkEngineResponseInfo}", ["timestamp", "networkType", "duration"]),
            ("{TelegramCore.NetworkEngineRequestFailure}", ["error", "info"]),
            ("{TelegramCore.OutgoingScheduleInfoMessageAttribute}", ["scheduleTime", "repeatPeriod"]),
            ("{TelegramCore.NotificationInfoMessageAttribute}", ["flags"]),
            ("{TelegramCore.NotificationInfoMessageAttributeFlags}", ["rawValue"])):
            actual = names(type)
            if type == "{TelegramCore.NetworkEngineResponseInfo}":
                check(type + " fields", response_info_matches(response_info),
                      json.dumps(response_info) if response_info else "native struct layout unavailable")
            else:
                check(type + " fields", actual == expected,
                      "" if actual == expected else f"expected {expected}; found {actual}")
        check("Request interception fields", all(x in names("{TelegramCore.NetworkEngineRequest}") for x in ("payload", "parse", "completedImpl")))
        for fragment in ("enqueueMessages7account",):
            check(fragment + " exported", any(fragment in n for n in core.exports))
        for class_name, expected in (
            ("_TtC12TelegramCore32NotificationInfoMessageAttribute", (20, 7)),
            ("_TtC12TelegramCore36OutgoingScheduleInfoMessageAttribute", (25, 7))):
            cls = core.classes.get(class_name)
            layout = struct.unpack_from("<IH", core.data, core.off(cls["address"] + 48, 6)) if cls else None
            check(class_name + " native allocation header", layout == expected, str(layout))
        enqueue_fields = fields.get("{TelegramCore.EnqueueMessage}", {}).get("fields", [])
        check("Outgoing enum attributes in both cases", len(enqueue_fields) == 2 and all("10attributes" in f["type"] for f in enqueue_fields))
        for fragment in ("messagesAtIds", "multiplePeersView", "transaction15", "TransactionC14deleteMessages"):
            check("Postbox " + fragment, any(fragment in n for n in postbox.exports))
        check("Signal generator initializer", "$s14SwiftSignalKit0B0CyACyxq_GAA10Disposable_pAA10SubscriberCyxq_GccfC" in signal.exports)
        for cls, method in (("MTProto", "initWithContext:datacenterId:usageCalculationInfo:requiredAuthToken:authTokenMasterDatacenterId:"),
                            ("MTProto", "addMessageService:"), ("MTProto", "stop"),
                            ("MTRequestMessageService", "initWithContext:"), ("MTRequestMessageService", "addRequest:"),
                            ("MTContext", "serialization")):
            check(cls + "." + method, method in mt.classes.get(cls, {}).get("methods", {}))
        check("Common update parser", "parseMessage:" in core.classes.get("_TtC12TelegramCore13Serialization", {}).get("methods", {}))
        for key in (b"TelegramSpoiler", b"Attribute__Spoiler"):
            check("Spoiler key " + key.decode(), key in ui.data)
        if extended:
            executable = info_name[:-len("Info.plist")] + info["CFBundleExecutable"]
            main = module.MachO(archive.read(executable), executable)
            check("Main executable contains arm64 slice", ["0x100000c", 0] in main.architectures)
            check("Main executable decrypted", bool(main.encryption) and all(x["cryptid"] == 0 for x in main.encryption))
            for symbol in (
                "$s7Postbox7MessageC12TelegramCoreE15isCopyProtectedSbyF",
                "$s7Postbox4PeerP12TelegramCoreE23isCopyProtectionEnabledSbvg",
                "$s12TelegramCore10EnginePeerO23isCopyProtectionEnabledSbvg"):
                check("Native protection UI binding " + symbol, symbol in core.exports and symbol in ui.imports)
            engine_metadata = core.exports.get("$s12TelegramCore10EnginePeerON")
            engine_layout = None
            if engine_metadata:
                kind = struct.unpack_from("<Q", core.data, core.off(engine_metadata, 8))[0]
                witnesses = core.pointer(engine_metadata - 8)
                size, stride = struct.unpack_from("<QQ", core.data, core.off(witnesses + 64, 16))
                engine_layout = (kind, size, stride)
            check("Native EnginePeer single-word ABI", engine_layout == (0x201, 8, 8), str(engine_layout))
            if protocol:
                flags = struct.unpack_from("<I", core.data, core.off(protocol + 24 + 12 * signature, 4))[0]
                check("Service requirement is an instance method", flags & 0xf == 1 and flags & 0x10 != 0, hex(flags))
            else:
                check("Service requirement is an instance method", False, "protocol missing")
            for image, symbol in (
                (core, "$s12TelegramCore20NetworkEngineRequestC9completedyys6ResultOyAA0cD8ResponseVAA0cdE7FailureVGF"),
                (core, "$s12TelegramCore15enqueueMessages7account6peerId8messages14SwiftSignalKit0J0CySay7Postbox07MessageG0VSgGAF7NoErrorOGAA7AccountC_AI04PeerG0VSayAA07EnqueueM0OGtF"),
                (postbox, "$s7Postbox9MessageIdV19decodeArrayFromDataySayACG10Foundation0G0VFZ"),
                (postbox, "$s7Postbox6PeerIdV21decodeArrayFromBufferySayACGAA04ReadG0CFZ"),
                (postbox, "$s7Postbox10ReadBufferC4dataAC10Foundation4DataV_tcfC"),
                (postbox, "$s7Postbox17MultiplePeersViewCMa"),
                (postbox, "$s7PostboxAAC17multiplePeersViewy14SwiftSignalKit0F0CyAA08MultiplecD0CAD7NoErrorOGSayAA6PeerIdVGF"),
                (postbox, "$s7PostboxAAC13messagesAtIdsy14SwiftSignalKit0F0CySayAA7MessageCGAD7NoErrorOGSayAA0H2IdVGF"),
                (postbox, "$s7PostboxAAC11transaction15userInteractive14ignoreDisabled_4file4line14SwiftSignalKit0J0CyxAH7NoErrorOGSb_SbxAA11TransactionCcSSSitlF"),
                (postbox, "$s7Postbox11TransactionC14deleteMessages_12forEachMediaySayAA9MessageIdVG_yAA0G0_pcSgtF"),
                (postbox, "$s7Postbox11TransactionC019messageIdsForGlobalD0ySayAA9MessageIdVGSays5Int32VGF"),
                (signal, "$s14SwiftSignalKit0B0C5start4next5error9completedAA10Disposable_pyxcSg_yq_cSgyycSgtF")):
                check("Exact export " + symbol, symbol in image.exports)
            for cls, methods in (
                ("MTRequest", ["setPayload:metadata:shortMetadata:responseParser:", "completed", "setCompleted:", "responseParser"]),
                ("MTRequestResponseInfo", ["initWithNetworkType:timestamp:duration:"]),
                ("MTRequestMessageService", ["mtProtoDidAddService:", "removeRequestByInternalId:"])):
                missing = [method for method in methods if method not in mt.classes.get(cls, {}).get("methods", {})]
                check("Legacy transport selectors " + cls, not missing, "missing " + str(missing) if missing else "")
            all_fields = {f["type"]: f for image in images.values() for f in image.fields}
            for type, expected in (
                ("{TelegramUI.ChatControllerImpl}", ["context", "chatLocation", "layoutActionOnViewTransitionAction"]),
                ("{TelegramCore.Account}", ["postbox", "network", "peerId", "basePath"]),
                ("{Postbox.Message}", ["id", "text", "attributes", "media", "peers", "timestamp", "threadId"]),
                ("{Postbox.PeerId}", ["namespace", "id"]),
                ("{Postbox.MessageId}", ["peerId", "namespace", "id"]),
                ("{Postbox.MediaBox}", ["basePath"]),
                ("{TelegramCore.TelegramUser}", ["id", "photo"]),
                ("{TelegramUI.ChatControllerNode}", ["setupSendActionOnViewUpdate", "messageTransitionNode"]),
                ("{TelegramUI.ChatMessageTransitionNodeImpl}", ["currentPendingItems"]),
                ("{ChatMessageInteractiveMediaNode.ChatMessageInteractiveMediaNode}", ["message", "extendedMediaOverlayNode"]),
                ("{ExtendedMediaOverlayNode}", ["iconNode", "dustNode"]),
                ("{InvisibleInkDustNode.MediaDustNode}", ["revealOnTap", "isRevealed"])):
                actual = [f["name"] for f in all_fields.get(type, {}).get("fields", [])]
                missing = [name for name in expected if name not in actual]
                check("Reflected path " + type, not missing, "missing " + str(missing) if missing else "")
            for cls, methods in (
                ("_TtC10TelegramUI18ChatControllerImpl", ["viewWillAppear:", "viewDidAppear:", "viewWillDisappear:", "secondaryRightNavigationButtonAction"]),
                ("ASDisplayNode", ["layout"]),
                ("ASControlNode", ["sendActionsForControlEvents:withEvent:"]),
                ("TGLocalization", ["initWithVersion:code:dict:isActive:"]),
                ("_TtC21DeviceLocationManager21DeviceLocationManager", ["locationManager:didUpdateLocations:"]),
                ("_TtC20InvisibleInkDustNode13MediaDustNode", ["tap:"])):
                missing = [method for method in methods if method not in ui.classes.get(cls, {}).get("methods", {})]
                check("UI selectors " + cls, not missing, "missing " + str(missing) if missing else "")
            for fragment, methods in (
                ("DocumentPickerViewController", ["initForOpeningContentTypes:asCopy:", "initWithDocumentTypes:inMode:"]),
                ("LegacyICloudFileController", ["documentPicker:didPickDocumentsAtURLs:", "documentPicker:didPickDocumentAtURL:"])):
                matches = [c for name, c in ui.classes.items() if "LegacyMediaPickerUI" in name and fragment in name]
                check("File picker " + fragment, any(all(method in c["methods"] for method in methods) for c in matches))
            for fragment in ("AdMessageAttribute", "StoryPeerListComponent", "StorySetIndicatorComponent", "AvatarStoryIndicatorComponent"):
                check("UI marker " + fragment, any(fragment in name for image in images.values() for name in image.classes))
    with Path(ipa).open("rb") as stream: sha256 = hashlib.file_digest(stream, "sha256").hexdigest()
    return dict(ipa=str(ipa), sha256=sha256, app=app, extended=extended, networkResponseInfoLayout=response_info,
                kind="static prerequisites, not runtime certification", checks=checks)

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--extended", action="store_true", help="Also inspect UI paths and exact linked symbols")
    args = parser.parse_args()
    result = verify(args.ipa, extended=args.extended)
    if args.output: args.output.write_text(json.dumps(result, indent=2), encoding="utf-8")
    for check in result["checks"]:
        print(("PASS " if check["passed"] else "FAIL ") + check["check"] + (": " + check["detail"] if check["detail"] else ""))
    failed = sum(not check["passed"] for check in result["checks"])
    print(f"{len(result['checks']) - failed}/{len(result['checks'])} static checks passed. Runtime tests still required.")
    raise SystemExit(1 if failed else 0)
