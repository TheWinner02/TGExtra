import argparse, json, plistlib, re, struct, zipfile, zlib
from pathlib import Path

def uleb(data, pos, end=None):
    end = len(data) if end is None else end
    value = shift = 0
    while pos < end and shift < 70:
        b = data[pos]; pos += 1
        value |= (b & 127) << shift
        if b < 128: return value, pos
        shift += 7
    raise ValueError("invalid ULEB")

def cstring(data, off, limit=2048):
    if not 0 <= off < len(data): return ""
    end = data.find(b"\0", off, min(len(data), off + limit))
    if end < 0: end = min(len(data), off + limit)
    return data[off:end].decode("utf-8", "replace")

class MachO:
    def __init__(self, data, name):
        self.name = name
        self.architectures = []
        if data[:4] in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
            wide = data[:4] == b"\xca\xfe\xba\xbf"
            count = struct.unpack_from(">I", data, 4)[0]
            choices = []
            for i in range(count):
                if wide: cpu, sub, off, size, align, reserved = struct.unpack_from(">iiQQII", data, 8+i*32)
                else: cpu, sub, off, size, align = struct.unpack_from(">iiIII", data, 8+i*20)
                choices.append((cpu, sub, off, size))
                self.architectures.append([hex(cpu), sub])
            chosen = next((x for x in choices if x[0] == 0x100000c and (x[1]&255)==0), choices[0])
            data = data[chosen[2]:chosen[2]+chosen[3]]
        if data[:4] != b"\xcf\xfa\xed\xfe": raise ValueError("not LE Mach-O 64")
        self.data = data
        _, cpu, sub, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack_from("<IiiIIIII", data)
        if not self.architectures: self.architectures = [[hex(cpu), sub]]
        self.segments=[]; self.sections=[]; self.exports={}; self.locals={}; self.imports=set()
        self.encryption=[]; self.dylibs=[]; self.formats=[]; self.bindings=[]; self.chained=None
        symtab = export_info = None
        pos=32
        for _ in range(ncmds):
            cmd, size=struct.unpack_from("<II",data,pos)
            if size < 8 or pos+size > len(data): raise ValueError("invalid load command")
            if cmd==0x19:
                _,_,seg,va,vsize,fo,fs,mp,ip,ns,sf=struct.unpack_from("<II16sQQQQiiII",data,pos)
                seg=seg.split(b"\0")[0].decode()
                self.segments.append(dict(name=seg,va=va,size=vsize,off=fo,filesize=fs))
                for i in range(ns):
                    st=struct.unpack_from("<16s16sQQIIIIIIII",data,pos+72+i*80)
                    self.sections.append(dict(name=st[0].split(b"\0")[0].decode(),seg=seg,va=st[2],size=st[3],off=st[4]))
            elif cmd==2: symtab=struct.unpack_from("<IIII",data,pos+8)
            elif cmd in (0x21,0x2c):
                co,cs,ci=struct.unpack_from("<III",data,pos+8)
                self.encryption.append(dict(offset=co,size=cs,cryptid=ci))
            elif cmd in (0xc,0x80000018,0x8000001f,0x80000023):
                no=struct.unpack_from("<I",data,pos+8)[0]
                self.dylibs.append(cstring(data,pos+no))
            elif cmd==0x80000033: export_info=struct.unpack_from("<II",data,pos+8)
            elif cmd in (0x22,0x80000022) and not export_info: export_info=struct.unpack_from("<II",data,pos+40)
            elif cmd==0x80000034: self.chained=struct.unpack_from("<II",data,pos+8)
            pos+=size
        self.base=next((s["va"] for s in self.segments if s["name"]=="__TEXT"),0)
        if symtab:
            so,count,stro,ss=symtab
            for i in range(count):
                ix,typ,sect,desc,value=struct.unpack_from("<IBBHQ",data,so+i*16)
                if not ix or ix>=ss or typ&0xe0: continue
                name=cstring(data,stro+ix)
                if name.startswith("_"): name=name[1:]
                if (typ&0xe)==0: self.imports.add(name)
                elif value:
                    self.locals[name]=value
                    if typ&1: self.exports[name]=value
        if export_info and export_info[1]: self.read_exports(*export_info)
        if self.chained: self.read_chained(*self.chained)
        self.classes=self.read_classes()
        self.fields=self.read_fields()

    def off(self, va, count=1):
        for s in self.segments:
            if s["va"] <= va and va+count <= s["va"]+s["filesize"]:
                return s["off"]+va-s["va"]
        raise ValueError("unmapped address %x" % va)

    def resolve(self, raw):
        for candidate in (raw, self.base+(raw&((1<<36)-1)), raw&((1<<36)-1),
                          self.base+(raw&0xffffffff)):
            try: self.off(candidate); return candidate
            except ValueError: pass
        return raw

    def pointer(self, va):
        return self.resolve(struct.unpack_from("<Q",self.data,self.off(va,8))[0])

    def text(self, va, limit=2048):
        return cstring(self.data,self.off(va),limit)

    def read_exports(self, off, size):
        blob=self.data[off:off+size]
        stack=[(0,"")]; seen=set()
        while stack and len(seen)<500000:
            node,prefix=stack.pop()
            if (node,prefix) in seen or node>=len(blob): continue
            seen.add((node,prefix))
            term,pos=uleb(blob,node); end=pos+term
            if term:
                fl,t=uleb(blob,pos)
                name=prefix[1:] if prefix.startswith("_") else prefix
                if fl&8:
                    self.exports[name]=None
                else:
                    address,t=uleb(blob,t)
                    self.exports[name]=self.base+address
            pos=end
            if pos>=len(blob): continue
            children=blob[pos];pos+=1
            for _ in range(children):
                edge=cstring(blob,pos);pos+=len(edge.encode())+1
                target,pos=uleb(blob,pos)
                stack.append((target,prefix+edge))

    def read_chained(self, off, size):
        version,starts,imports,symbols,count,fmt,symfmt=struct.unpack_from("<7I",self.data,off)
        names=self.data[off+symbols:off+size]
        if symfmt==1: names=zlib.decompress(names)
        for i in range(count):
            if fmt in (1,2):
                word=struct.unpack_from("<I",self.data,off+imports+i*(4 if fmt==1 else 8))[0]
                nameoff=word>>9
            elif fmt==3:
                word=struct.unpack_from("<Q",self.data,off+imports+i*16)[0]
                nameoff=word>>32
            else: break
            name=cstring(names,nameoff)
            name=name[1:] if name.startswith("_") else name
            self.imports.add(name)
            self.bindings.append(name)
        segcount=struct.unpack_from("<I",self.data,off+starts)[0]
        for i in range(segcount):
            seg=struct.unpack_from("<I",self.data,off+starts+4+i*4)[0]
            if seg:
                pf=struct.unpack_from("<H",self.data,off+starts+seg+6)[0]
                self.formats.append(pf)

    def binding_symbol(self, va):
        # DYLD_CHAINED_PTR_64 / DYLD_CHAINED_PTR_64_OFFSET share this bind
        # encoding. Do not interpret authenticated or unknown pointer formats.
        if not self.formats or not set(self.formats).issubset({2, 6}): return None
        raw=struct.unpack_from("<Q",self.data,self.off(va,8))[0]
        ordinal=raw&0xffffff
        if raw>>63 and ordinal<len(self.bindings): return self.bindings[ordinal]
        return None

    def methods(self, va):
        if not va: return {}
        try:
            p=self.off(va,8); ent,count=struct.unpack_from("<II",self.data,p)
            small=bool(ent&0x80000000); direct=bool(ent&0x40000000)
            stride=ent&0xffff
            if count>20000 or stride<(12 if small else 24): return {}
            result={}
            for i in range(count):
                item=va+8+i*stride; p=self.off(item,stride)
                if small:
                    nr,tr,ir=struct.unpack_from("<iii",self.data,p)
                    nv=item+nr
                    if not direct: nv=self.pointer(nv)
                    tv=item+4+tr; imp=item+8+ir
                else:
                    nv=self.pointer(item);tv=self.pointer(item+8);imp=self.pointer(item+16)
                name=self.text(nv);types=self.text(tv)
                result[name]=dict(types=types,address=imp)
            return result
        except (ValueError,struct.error,UnicodeError): return {}

    def read_classes(self):
        result={}
        for s in self.sections:
            if s["name"]!="__objc_classlist": continue
            for i in range(s["size"]//8):
                try:
                    va=self.pointer(s["va"]+i*8)
                    ro_raw=struct.unpack_from("<Q",self.data,self.off(va+32,8))[0]
                    ro=self.resolve(ro_raw&~7)
                    name=self.text(self.pointer(ro+24))
                    if not name or len(name)>300 or not all(c.isprintable() for c in name): continue
                    result[name]=dict(address=va,methods=self.methods(self.pointer(ro+32)),
                                      instanceSize=struct.unpack_from("<I",self.data,self.off(ro+8,4))[0])
                except (ValueError,struct.error,UnicodeError): continue
        return result

    def context(self, va, depth=0):
        if depth>12:return "?"
        try:
            p=self.off(va,12)
            flags,parent,name=struct.unpack_from("<Iii",self.data,p)
            kind=flags&31
            if kind not in (0,3,16,17,18): return "?"
            label=self.text(va+8+name)
            if parent:
                target=va+4+(parent&~1)
                if parent&1: target=self.pointer(target)
                prefix=self.context(target,depth+1)
                if prefix!="?":return prefix+"."+label
            return label
        except (ValueError,struct.error):return "?"

    def type_name(self, va):
        out=[];p=self.off(va);start=p
        while p<len(self.data) and p<start+1000:
            b=self.data[p]
            if b==0:break
            if 1<=b<=0x17:
                rel=struct.unpack_from("<i",self.data,p+1)[0]
                target_va=va+(p-start)+1+rel
                if b in (2,4,6,8):
                    try:
                        binding=self.binding_symbol(target_va)
                        if binding:
                            primitive={"$ss5Int32VMn":"Swift.Int32", "$ss5Int64VMn":"Swift.Int64"}.get(binding)
                            out.append("{"+(primitive or "external:"+binding)+"}")
                            p+=5
                            continue
                        target_va=self.pointer(target_va)
                    except ValueError:pass
                out.append("{"+self.context(target_va)+"}")
                p+=5
            elif 0x18<=b<=0x1f:
                out.append("{absolute}");p+=9
            else:
                out.append(chr(b) if b<128 else "?");p+=1
        return "".join(out)

    def read_fields(self):
        result=[]
        for s in self.sections:
            if s["name"]!="__swift5_fieldmd":continue
            pos=s["off"];end=pos+s["size"]
            while pos+16<=end:
                tr,sr,kind,recsize,count=struct.unpack_from("<iiHHI",self.data,pos)
                if recsize<12 or count>5000 or pos+16+count*recsize>end:break
                va=s["va"]+pos-s["off"]
                try:type_name=self.type_name(va+tr) if tr else "?"
                except (ValueError,struct.error):type_name="?"
                fields=[]
                for i in range(count):
                    fp=pos+16+i*recsize;fv=s["va"]+fp-s["off"]
                    flags,typ,name=struct.unpack_from("<Iii",self.data,fp)
                    try:label=self.text(fv+8+name) if name else ""
                    except ValueError:label="?"
                    try:ftype=self.type_name(fv+4+typ) if typ else ""
                    except (ValueError,struct.error):ftype="?"
                    fields.append(dict(name=label,type=ftype))
                result.append(dict(type=type_name,kind=kind,typeReference=va+tr if tr else None,fields=fields))
                pos+=16+count*recsize
        return result

    def struct_layout(self, type_name):
        """Read an emitted non-generic struct metadata/VWT, never guess offsets."""
        record=next((f for f in self.fields if f["type"]==type_name and f["kind"]==0),None)
        if not record or not record["typeReference"]: return None
        reference=record["typeReference"]
        if self.data[self.off(reference)]!=1: return None
        descriptor=reference+1+struct.unpack_from("<i",self.data,self.off(reference+1,4))[0]
        if struct.unpack_from("<I",self.data,self.off(descriptor,4))[0]&31!=17: return None
        count,vector=struct.unpack_from("<II",self.data,self.off(descriptor+20,8))
        if count!=len(record["fields"]) or not 0<count<=64 or not 2<=vector<=64: return None
        matches=[]
        for section in self.sections:
            if section["seg"] not in ("__DATA", "__DATA_CONST", "__AUTH", "__AUTH_CONST"): continue
            try: self.off(section["va"],section["size"])
            except ValueError: continue  # Zero-fill sections have no file data.
            start=section["off"]; end=start+section["size"]
            while True:
                pos=self.data.find(struct.pack("<Q",0x200),start,end)
                if pos<0: break
                start=pos+1
                meta=section["va"]+pos-section["off"]
                if meta%8: continue
                try:
                    if self.pointer(meta+8)!=descriptor: continue
                    offsets=struct.unpack_from("<"+"I"*count,self.data,self.off(meta+vector*8,4*count))
                    witnesses=self.pointer(meta-8)
                    size,stride,flags=struct.unpack_from("<QQI",self.data,self.off(witnesses+64,20))
                    matches.append(dict(size=size,stride=stride,alignment=(flags&255)+1,
                        fields=[dict(f,offset=o) for f,o in zip(record["fields"],offsets)]))
                except (ValueError,struct.error): continue
        if not matches or any(candidate!=matches[0] for candidate in matches[1:]): return None
        return matches[0]

    def summary(self):
        return dict(name=self.name,architectures=self.architectures,encryption=self.encryption,
                    chainedPointerFormats=sorted(set(self.formats)),exports=self.exports,
                    imports=sorted(self.imports),classes=self.classes,fields=self.fields,
                    sections=[s for s in self.sections if s["name"] in ("__text","__swift5_types","__swift5_fieldmd","__objc_methname","__cstring")])

def audit(path):
    result=dict(ipa=str(path),images=[],errors=[])
    with zipfile.ZipFile(path) as z:
        info=next(n for n in z.namelist() if n.startswith("Payload/") and n.count("/")==2 and n.endswith(".app/Info.plist"))
        metadata=plistlib.loads(z.read(info));root=info[:-len("Info.plist")]
        result["app"]={k:metadata.get(k) for k in ("CFBundleIdentifier","CFBundleShortVersionString","CFBundleVersion","MinimumOSVersion","DTSDKName","DTXcodeBuild","CFBundleExecutable")}
        for n in z.namelist():
            if not n.startswith(root) or n.endswith("/"):continue
            with z.open(n) as f: magic=f.read(4)
            if magic not in (b"\xcf\xfa\xed\xfe",b"\xca\xfe\xba\xbe",b"\xca\xfe\xba\xbf"):continue
            try:
                image=MachO(z.read(n),n)
                result["images"].append(image.summary())
            except Exception as e:result["errors"].append(dict(image=n,error=repr(e)))
    return result

if __name__=="__main__":
    a=argparse.ArgumentParser();a.add_argument("ipa");a.add_argument("output")
    args=a.parse_args()
    result=audit(args.ipa)
    Path(args.output).write_text(json.dumps(result,ensure_ascii=False,indent=2),encoding="utf-8")
    print(json.dumps(dict(app=result["app"],images=[dict(name=x["name"],architectures=x["architectures"],encryption=x["encryption"],pointerFormats=x["chainedPointerFormats"],exports=len(x["exports"]),classes=len(x["classes"]),fieldTypes=len(x["fields"])) for x in result["images"]],errors=result["errors"]),indent=2))
