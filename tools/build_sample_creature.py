"""Generate an original rigid-node glTF test asset compatible with the GLB import path."""
import base64
import json
import math
import pathlib
import struct

root = pathlib.Path(__file__).resolve().parents[1]
data = bytearray()
views, accessors, nodes, meshes = [], [], [], []
def accessor(values, kind, components, code="f", bounds=False):
    while len(data) % 4:
        data.append(0)
    offset = len(data)
    flat = [v for row in values for v in row]
    data.extend(struct.pack("<" + code * len(flat), *flat))
    views.append(dict(buffer=0, byteOffset=offset, byteLength=len(data)-offset))
    entry = dict(bufferView=len(views)-1, componentType=5126 if code=="f" else 5123,
                 count=len(values), type=kind)
    if bounds:
        entry.update(min=[min(v[i] for v in values) for i in range(components)],
                     max=[max(v[i] for v in values) for i in range(components)])
    accessors.append(entry)
    return len(accessors)-1

# Flat normals, cube centered at origin. Each articulated pivot owns a mesh child.
positions, normals, indices = [], [], []
for axis in range(3):
    for sign in (-1, 1):
        a,b = (axis+1)%3,(axis+2)%3
        start=len(positions)
        for u,v in [(-1,-1),(1,-1),(1,1),(-1,1)]:
            p=[0,0,0]; p[axis]=sign*.5; p[a]=u*.5; p[b]=v*.5
            n=[0,0,0]; n[axis]=sign
            positions.append(p); normals.append(n)
        winding=[0,1,2,0,2,3] if sign==1 else [0,2,1,0,3,2]
        indices.extend((start+i,) for i in winding)
pa=accessor(positions,"VEC3",3,bounds=True)
na=accessor(normals,"VEC3",3)
ia=accessor(indices,"SCALAR",1,"H")
for i in range(4):
    meshes.append(dict(primitives=[dict(attributes=dict(POSITION=pa,NORMAL=na),indices=ia, material=i)]))
def node(name, translation, parent=None, **extra):
    i=len(nodes); nodes.append(dict(name=name,translation=translation,**extra))
    if parent is not None: nodes[parent].setdefault("children",[]).append(i)
    return i
def part(name, parent, pivot, center, size, material):
    i=node(name,pivot,parent)
    node(name+"_mesh",center,i,mesh=material,scale=size)
    return i
body=part("Torso",None,[0,1.05,0],[0,.24,0],[.5,.48,.28],0)
head=part("Head",body,[0,.49,0],[0,.16,0],[.32,.32,.32],1)
for x in (-.075,.075):
    node("Eye_"+str(x),[x,.2,.165],head,mesh=3,scale=[.035,.035,.02])
arms=[]; legs=[]
for sign,side in [(-1,"L"),(1,"R")]:
    arm=part("Arm"+side,body,[sign*.32,.42,0],[0,-.16,0],[.15,.32,.16],0)
    fore=part("Forearm"+side,arm,[0,-.3,0],[0,-.115,0],[.13,.23,.14],1)
    hand=part("Hand"+side,fore,[0,-.23,0],[0,-.065,0],[.13,.13,.14],1)
    node("Socket"+side,[0,-.11,0],hand)
    leg=part("Leg"+side,body,[sign*.135,0,0],[0,-.22,0],[.22,.44,.23],2)
    shin=part("Shin"+side,leg,[0,-.44,0],[0,-.21,0],[.19,.42,.2],2)
    part("Foot"+side,shin,[0,-.42,0],[0,-.07,.06],[.21,.14,.33],3)
    arms.append((arm,fore)); legs.append((leg,shin))
animations=[]
def clip(name, duration, poses, looping):
    times=accessor([(0,),(duration/2,),(duration,)],"SCALAR",1,bounds=True)
    samplers=[]; channels=[]
    for target, angles in poses:
        rotations=[(math.sin(a/2),0,0,math.cos(a/2)) for a in angles]
        out=accessor(rotations,"VEC4",4)
        channels.append(dict(sampler=len(samplers),target=dict(node=target,path="rotation")))
        samplers.append(dict(input=times,output=out,interpolation="LINEAR"))
    animations.append(dict(name=name,samplers=samplers,channels=channels))
moving=[(arms[0][0],1),(arms[1][0],-1),(legs[0][0],-1),(legs[1][0],1),(arms[0][1],.35),(arms[1][1],-.35),(legs[0][1],-.3),(legs[1][1],.3)]
for name,duration,angle in [("Idle",1.6,.035),("Walk",.8,.55),("Run",.55,.9)]:
    clip(name,duration,[(i,[s*angle,-s*angle,s*angle]) for i,s in moving],True)
for name,duration,angle in [("Jump",.3,.55),("Fall",.5,.32),("Land",.25,.25)]:
    clip(name,duration,[(i,[s*angle,s*angle/2,0]) for i,s in moving],False)
asset=dict(asset=dict(version="2.0",generator="Erelia original sample generator"),scene=0,
           scenes=[dict(nodes=[body])],nodes=nodes,meshes=meshes,animations=animations,
           materials=[dict(pbrMetallicRoughness=dict(baseColorFactor=c,metallicFactor=0,roughnessFactor=.9))
                      for c in [[.12,.42,.65,1],[.85,.61,.43,1],[.19,.24,.31,1],[.12,.09,.08,1]]],
           buffers=[dict(byteLength=len(data),uri="data:application/octet-stream;base64,"+base64.b64encode(data).decode())],
           bufferViews=views,accessors=accessors)
(root/"content/creatures/hero.gltf.txt").write_text(json.dumps(asset,separators=(",",":"))+"\n")
