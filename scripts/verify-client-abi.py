"""Static prerequisites only; this does not execute an iOS app or certify it."""
import argparse
import hashlib
import importlib.util
import json
import struct
import sys
import zipfile
from pathlib import Path

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("macho_audit", Path(__file__).with_name("macho-audit.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

def verify(ipa):
    checks = []
    def check(name, passed, detail=""):
        checks.append(dict(check=name, passed=bool(passed), detail=detail))
    with zipfile.ZipFile(ipa) as archive:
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
            check(type + " fields", names(type) == expected)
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
    with Path(ipa).open("rb") as stream: sha256 = hashlib.file_digest(stream, "sha256").hexdigest()
    return dict(ipa=str(ipa), sha256=sha256, kind="static prerequisites, not runtime certification", checks=checks)

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    result = verify(args.ipa)
    if args.output: args.output.write_text(json.dumps(result, indent=2), encoding="utf-8")
    for check in result["checks"]:
        print(("PASS " if check["passed"] else "FAIL ") + check["check"] + (": " + check["detail"] if check["detail"] else ""))
    failed = sum(not check["passed"] for check in result["checks"])
    print(f"{len(result['checks']) - failed}/{len(result['checks'])} static checks passed. Runtime tests still required.")
    raise SystemExit(1 if failed else 0)
