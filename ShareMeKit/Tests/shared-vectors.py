"""Prints the fixed values in SharedVectorTests, without using any of our Swift code.

pip install cryptography==51.0.1 pyhpke==0.6.5
keyChange differs on every run, because its sender picks a fresh key. The rest never does.
"""
import base64, hashlib, json, struct
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from cryptography.hazmat.primitives import hashes
from pyhpke import CipherSuite, KEMId, KDFId, AEADId, KEMKey
raw=lambda k:k.public_key().public_bytes_raw()
u=lambda b:base64.urlsafe_b64encode(b).rstrip(b"=").decode()
b=lambda b_:base64.b64encode(b_).decode()
n=lambda v:struct.pack(">Q",v)
ctx=lambda label,parts:b"".join(n(len(p))+p for p in [label.encode()]+parts)
seq=lambda start,c:bytes((start+i)%256 for i in range(c))
js=lambda o:json.dumps(o,sort_keys=True,separators=(",",":"),ensure_ascii=False).encode()
def pad(j,used=0):
    size=-(-(used+len(j))//1024)*1024
    return j+b" "*(size-used-len(j))
class P:
    def __init__(s,start):
        s.secret=seq(start,64)
        s.sign=Ed25519PrivateKey.from_private_bytes(s.secret[:32]); s.recv=X25519PrivateKey.from_private_bytes(s.secret[32:])
        s.id=hashlib.sha256(ctx("shared/member-id/1",[raw(s.sign)])).digest()[:16]
owner,guest=P(1),P(101)
coll=seq(0xA0,16); save=seq(0xB0,16); inst=seq(0xC0,16)
keys=seq(10,32)+seq(60,32)
def rec(kind,subject,who,body,keyno,count,nonce):
    parts=[coll,kind.encode(),subject,who.id,n(keyno),inst,n(count)]
    j=pad(js(body),96)
    sig=who.sign.sign(ctx("shared/signature/1",parts+[j]))
    sealed=nonce+ChaCha20Poly1305(keys[(keyno-1)*32:keyno*32]).encrypt(nonce,sig+raw(who.sign)+j,ctx("shared/record/1",parts))
    return json.dumps(dict(format=1,kind=kind,subject=u(subject),author=u(who.id),keyNumber=keyno,installation=u(inst),count=count,sealed=b(sealed)),separators=(",",":"))
content=dict(title="One-pan lemon orzo 🍋",summary="Dinner in 20 minutes",category="recipe",platform="instagram",author="@ana",
  url="https://www.instagram.com/reel/abc/",imageURL="https://i.ytimg.com/a.jpg?x=1",
  details=dict(recipe=dict(servings="4",ingredients=["1 cup orzo","1 lemon"],steps=["Boil","Mix"])))
out={}
out["info"]=rec("info",coll,owner,dict(name="Dinners for us"),1,1,seq(1,12))
out["infoWithView"]=rec("info",coll,owner,dict(name="Photocards",view="haveWant",doneWord="Have it"),1,6,seq(8,12))
out["member"]=rec("member",guest.id,guest,dict(name="Ben",publicKey=b(raw(guest.recv))),1,2,seq(2,12))
out["save"]=rec("save",save,owner,content,2,3,seq(3,12))
lists=dict(title="Seoul in a day",category="trip",platform="web",details=dict(places=[dict(name="Café Onion",city="Seoul",latitude=37.5,longitude=127.25),dict(name="N Seoul Tower")],
  facts=["Season: spring"],list=["Transit card","Umbrella"],steps=["Start early","Walk"]))
out["saveWithLists"]=rec("save",save,owner,lists,2,7,seq(9,12))
out["done"]=rec("done",save,guest,dict(done=True,at=1766361600),2,4,seq(4,12))
out["removed"]=rec("removed",save,guest,{},2,5,seq(5,12))
inv,secret=seq(0xD0,16),seq(200,32)
kdf=lambda l:HKDF(hashes.SHA256(),32,inv,l.encode()).derive(secret)
out["code"]=u(inv)+"."+u(secret); out["joinToken"]=b(kdf("shared/join-token/1"))
def piece(name,body,nonce):
    return b(b"\1"+nonce+ChaCha20Poly1305(kdf(f"shared/{name}-key/1")).encrypt(nonce,pad(js(body)),ctx(f"shared/{name}/1",[inv])))
gone={u(seq(0xE0,16)):{u(seq(0xF0,16)):41}}
change=lambda keys:dict(keys=b(keys),members=sorted([u(owner.id),u(guest.id)]),departed=gone,attempt=3)
out["greeting"]=piece("greeting",dict(name="Dinners for us",ownerName="Ana"),seq(6,12))
out["welcome"]=piece("welcome",dict(collection=u(coll),owner=u(owner.id),change=dict(keys=b(keys[:32]),members=[u(owner.id)],departed={},attempt=1)),seq(7,12))
suite=CipherSuite.new(KEMId.DHKEM_X25519_HKDF_SHA256,KDFId.HKDF_SHA256,AEADId.CHACHA20_POLY1305)
enc,s=suite.create_sender_context(KEMKey.from_pyca_cryptography_key(guest.recv.public_key()),info=ctx("shared/keys/1",[coll,owner.id,guest.id]),
   sks=KEMKey.from_pyca_cryptography_key(owner.recv))
out["keyChange"]=b(b"\1"+enc+s.seal(pad(js(change(keys)))))
out["ownerID"],out["guestID"],out["ownerPublicKey"]=u(owner.id),u(guest.id),b(raw(owner.recv))
out["guestPublicKey"]=b(raw(guest.recv))
out["collection"],out["saveID"],out["installation"]=u(coll),u(save),u(inst)
q=lambda s: '#"'+s+'"#' if '"' in s else '"'+s+'"'
print("    private enum Fixed {")
for k,v in out.items(): print(f"        static let {k} = {q(v)}")
print("    }")
