"""The First Light meadow: the deck in a dawn meadow. Blender 5.2, Cycles. Distances in metres, z up, y away.

scripts/build-meadow.sh runs it:
    Blender --background --factory-startup --python Models/meadow.py -- --export <folder> [--samples 96]
bakes the dawn light into the colours of every plant and of the earth, and writes the app's `meadow.bin`.
    ... -- --stills [--final] [--views Side,Top,Meadow,Detail] [--save]
renders the reference stills of the same scene into build/meadow/ (--save also writes the Blender file there).
"""
import ast,sys,math,json,struct,types,random,argparse,time,zlib
from pathlib import Path
from math import radians,sin,cos,pi,sqrt
import bpy,numpy as np
from mathutils import Matrix,Vector
sys.dont_write_bytecode=True
PROJECT=Path(__file__).resolve().parent.parent
ROOT=PROJECT/'build'/'meadow'
WORK=ROOT
WORK.mkdir(parents=True,exist_ok=True)
arg=argparse.ArgumentParser()
arg.add_argument('--export')
arg.add_argument('--stills',action='store_true')
arg.add_argument('--final',action='store_true')
arg.add_argument('--save',action='store_true')
arg.add_argument('--views',default='Side,Top,Meadow,Detail')
arg.add_argument('--name',default='draft')
arg.add_argument('--width',type=int)
arg.add_argument('--samples',type=int)
arg.add_argument('--label')
a=arg.parse_args(sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else [])
W=a.width or (3840 if a.final else 1152)
N=a.samples or (144 if a.final else 16)
if bpy.data.filepath: raise RuntimeError("Start from a new background session")
assert bpy.ops.wm.read_factory_settings(use_empty=True)=={'FINISHED'}
S=bpy.context.scene
S.name="First Light"
S.unit_settings.system='METRIC'
S.unit_settings.scale_length=1.
def collection(name):
    c=bpy.data.collections.new(name)
    S.collection.children.link(c)
    return c
deck=collection("01  ·  Record Player")
field=collection("02  ·  Meadow grasses")
herbs=collection("03  ·  Wildflowers and clover")
wet=collection("04  ·  Dew")
rig=collection("05  ·  Dawn light")
lenses=collection("06  ·  Fixed cameras")
def node(m,kind):
    return next(n for n in m.node_tree.nodes if n.type==kind)
def bsdf(m):return node(m,'BSDF_PRINCIPLED')
def surface(name,col,rough=.48,metal=0.):
    m=bpy.data.materials.new(name)
    b=bsdf(m).inputs
    b['Base Color'].default_value=(*col,1)
    b['Roughness'].default_value=rough
    b['Metallic'].default_value=metal
    return m
def thin(m,frac=.37,boost=(1.4,1.16,.7),attr=False):
    tree=m.node_tree
    out=node(m,'OUTPUT_MATERIAL')
    b=bsdf(m)
    def link(x,y): tree.links.new(x,y)
    t=tree.nodes.new('ShaderNodeBsdfTranslucent')
    mix=tree.nodes.new('ShaderNodeMixShader')
    mul=tree.nodes.new('ShaderNodeVectorMath')
    mul.operation='MULTIPLY'
    b.location=(-160,270);mul.location=(-390,-260);t.location=(-160,-270);mix.location=(150,40);out.location=(405,40)
    mul.inputs[1].default_value=boost
    if attr:
        v=tree.nodes.new('ShaderNodeAttribute')
        v.attribute_name='pigment';v.location=(-775,0)
        link(v.outputs['Color'],b.inputs['Base Color'])
        link(v.outputs['Color'],mul.inputs[0])
    else:mul.inputs[0].default_value=b.inputs['Base Color'].default_value[:3]
    link(mul.outputs[0],t.inputs['Color'])
    mix.inputs[0].default_value=frac
    link(b.outputs[0],mix.inputs[1]);link(t.outputs[0],mix.inputs[2]);link(mix.outputs[0],out.inputs['Surface'])
    return m
def build_player():
    # Load only the reusable model builders. Neither of the project's entry points runs.
    sys.path.insert(0,str(PROJECT/'Models'))
    import turntable as tt
    fn=PROJECT/'Models'/'render.py'
    r=types.ModuleType('beauty')
    r.__file__=str(fn)
    source=ast.parse(fn.read_text())
    source.body=[s for s in source.body if not isinstance(s,ast.Expr)]
    exec(compile(source,str(fn),'exec'),r.__dict__)
    tt.make_materials()
    tt.build_plinth()
    spin=tt.build_platter()
    tt.build_controls()
    tt.build_tonearm_base()
    arm=tt.build_tonearm()
    r.add_record(spin);r.pose_arm(arm); r.light_lamp()
    for name in ('LabelInner','LabelRing'):
        bpy.data.objects.remove(bpy.data.objects[name],do_unlink=True)
    label=tt.M['label']
    tree=label.node_tree
    if a.label:
        # The stills' own record label; the app prints the album's cover there.
        uv=tree.nodes.new('ShaderNodeTexCoord')
        im=tree.nodes.new('ShaderNodeTexImage')
        im.image=bpy.data.images.load(a.label)
        uv.location=(-780,80);im.location=(-530,80)
        tree.links.new(uv.outputs['Generated'],im.inputs['Vector'])
        tree.links.new(im.outputs['Color'],bsdf(label).inputs['Base Color'])
    bsdf(label).inputs['Specular IOR Level'].default_value=.16
    # Pressed vinyl and six silent lead-ins, including a fine raised outer lip.
    v=tt.M['vinyl'];b=bsdf(v).inputs
    b['Base Color'].default_value=(.0018,.0022,.003,1.)
    b['Roughness'].default_value=.180
    b['Anisotropic'].default_value=.974
    node(v,'BUMP').inputs['Strength'].default_value=.19
    land=surface('Silent band',(.003,.004,.005),.135)
    def ring(rad,width,depth,mat,name):
        ph=np.linspace(0,2*pi,641)[:-1]
        points=[(tt.SPINDLE[0]+rr*cos(p),rr*sin(p),tt.PLATTER_TOP+depth) for p in ph for rr in (rad-width,rad)]
        faces=[(j,j+1,(j+3)%1280,(j+2)%1280) for j in range(0,1280,2)]
        m=bpy.data.meshes.new(name);m.from_pydata(points,[],faces);m.update()
        o=bpy.data.objects.new(name,m);S.collection.objects.link(o)
        o.data.materials.append(mat);o.parent=spin;o.matrix_parent_inverse=spin.matrix_world.inverted()
    for i,radius in enumerate([.14945,.1468,.1344,.122,.103,.0875,.071,.0589]):
        ring(radius,.00185 if i==0 else .00070,.002009,land,'Run-in %02d'%(i+1))
    ring(.047,.00028,.002209,land,'Label embossing')
    b=bsdf(tt.M['plinth']).inputs
    b['Base Color'].default_value=(.027,.036,.042,1)
    b['Roughness'].default_value=.49
    bsdf(tt.M['label_ring']).inputs['Roughness'].default_value=.155
    for o in list(S.collection.objects):
        deck.objects.link(o);S.collection.objects.unlink(o)
    bpy.context.view_layer.update()
def make_camera(title,at,target,fov,aperture=None,focus=None):
    data=bpy.data.cameras.new(title);data.sensor_fit='VERTICAL';data.sensor_height=24
    data.angle_y=radians(fov);data.clip_start=.009;data.clip_end=30
    ob=bpy.data.objects.new(title,data);lenses.objects.link(ob);ob.location=at
    vec=(Vector(target)-Vector(at)).normalized()
    ob.rotation_euler=(0,0,0) if vec.z<-.99999 else vec.to_track_quat('-Z','Y').to_euler()
    if aperture:
        data.dof.use_dof=True
        data.dof.focus_distance=(Vector(focus or target)-Vector(at)).dot(vec)
        data.dof.aperture_fstop=aperture
        data.dof.aperture_blades=9
    return ob
def lamp(title,typ,at,target,power,c,size):
    l=bpy.data.lights.new(title,typ)
    l.energy=power;l.color=c
    if typ=='AREA':
        l.shape='RECTANGLE'; l.size,l.size_y=size
    else:l.angle=radians(size)
    o=bpy.data.objects.new(title,l);rig.objects.link(o)
    o.location=at;o.rotation_euler=(Vector(target)-Vector(at)).to_track_quat('-Z','Y').to_euler()
    return o
def light():
    w=bpy.data.worlds.new("Cool open sky")
    S.world=w
    bg=node(w,'BACKGROUND');bg.inputs[0].default_value=(.52,.72,.94,1);bg.inputs[1].default_value=.61
    lamp('First sun','SUN',(-1.,.56,.39),(0,0,0),16.7,(1.,.728,.369),1.65)
    lamp('Low sky bounce','AREA',(.18,-.67,.29),(0,0,0),5.65,(.86,.91,1.),(.93,.52))
    lamp('Rim on the arm','AREA',(.76,.38,.29),(.05,.06,.02),1.3,(.78,.92,1.),(.18,.53))
    lamp('Sky break in vinyl','AREA',(-.51,.39,.92),(-.048,0,.022),.44,(1,.92,.78),(.13,.29))
    lamp('Long horizon','AREA',(-.54,.76,.70),(-.035,0,.025),.63,(1.,.91,.76),(.24,.26))
    for name,at,brightness,size in [('Long break',(.068,.70,.72),7.0,(.058,.18)),('Silk',(.51,.08,.855),4.6,(.061,.19))]:
        source=lamp(name,'AREA',at,(-.048,0,.024),brightness,(1.,.94,.83),size)
        source.visible_diffuse=False
        source.visible_transmission=False
    # A few out-of-frame leafy boughs shape patches of sunlight on the meadow edges.
    rng=random.Random(42)
    direction=Vector((-1,.56,.39)).normalized()
    ortho=Vector((.56,1.,0)).normalized()
    axis=direction.cross(ortho)
    coords=[];faces=[];centres=[]
    for x,y,scale in [(-.46,.23,.13),(-.46,-.056,.146),(-.04,-.344,.115),(.39,-.26,.12),(.382,.148,.14),(.17,.44,.103),(-.20,.497,.14),(-.061,.275,.073)]:
        for k in range(46):
            base=Vector((x+rng.gauss(0,scale*.45),y+rng.gauss(0,scale*.56),-.042))+direction*1.48
            theta=rng.uniform(0,pi)
            len1=scale*rng.uniform(.068,.339);len2=len1*rng.uniform(.29,.68)
            v1=(ortho*cos(theta)+axis*sin(theta))*len1
            v2=(axis*cos(theta)-ortho*sin(theta))*len2
            faces.append(list(range(len(coords),len(coords)+8)));centres.append(base)
            for t in range(8):
                coords.append(base+v1*cos(pi*t/4)+v2*sin(pi*t/4))
    mesh=bpy.data.meshes.new('Alder canopy');mesh.from_pydata(coords,[],faces);mesh.update()
    # The same leaves for the app, which shades the deck with them: each a fan, its centre and then its rim.
    rim=np.array([tuple(c) for c in coords],dtype='f').reshape(-1,8,3)
    rim=np.concatenate((rim,rim[:,:1]),1)
    hub=np.repeat(np.array([tuple(c) for c in centres],dtype='f')[:,None,:],9,1)
    SHADE.append(np.stack((hub,rim),1))
    o=bpy.data.objects.new('Alder  /  filtered sunlight',mesh);rig.objects.link(o)
    o.visible_camera=False;o.visible_glossy=False;o.visible_diffuse=False;o.visible_transmission=False
    o.display_type='WIRE'
    o.data.materials.append(surface("Alder silhouette",(.007,.017,.004)))
    # Narrow reflection of a bright sky opening. Limit to the disc so the
    # tonearm and plinth keep the contrast of the meadow's softer ambient sky.
    receiver=bpy.data.collections.new('Vinyl only')
    for ob in deck.objects:
        if ob.name.startswith('Run-in') or ob.name=='Record':receiver.objects.link(ob)
    for i,(loc,strength) in enumerate([((.02,-.49,.95),14.1),((-.565,.442,.765),1.45)]):
        rim=lamp('Sun glint %d'%i,'AREA',loc,(-.048,0,.024),strength,(1.,.90,.73),(.043,.128))
        rim.light_linking.receiver_collection=receiver
        rim.visible_diffuse=False
    drops=bpy.data.collections.new('Dew only')
    for ob in wet.objects:drops.objects.link(ob)
    sparkle=lamp('Bright edge of sky','AREA',(-.36,.74,.41),(0,0,-.035),165,(1.,.89,.65),(.54,.24))
    sparkle.light_linking.receiver_collection=drops
    sparkle.visible_diffuse=False
    sparkle.visible_transmission=False
GRIDS={}
SHADE=[]
def mesh_grid(name,verts,mat,coll,rgb=None,roots=None,loose=1.):
    # N folded surfaces, along their length and across their width. `roots` is where each one's plant stands
    # in the ground, for the breeze; without it the surface never moves. `loose` scales how far it sways.
    n,h,w,_=verts.shape
    m=bpy.data.meshes.new(name)
    m.vertices.add(n*w*h);m.vertices.foreach_set('co',np.ascontiguousarray(verts,dtype='f').ravel())
    idx=np.arange(n*w*h,dtype='i').reshape(n,h,w)[:,:-1,:-1]
    q=np.stack((idx,idx+w,idx+w+1,idx+1),axis=-1).reshape(-1,4)
    m.loops.add(q.size);m.polygons.add(len(q))
    m.loops.foreach_set('vertex_index',q.ravel())
    m.polygons.foreach_set('loop_start',np.arange(0,q.size,4,dtype='i'))
    m.polygons.foreach_set('use_smooth',np.ones(len(q),bool))
    m.update(calc_edges=True)
    if rgb is not None:
        attr=m.attributes.new('pigment','FLOAT_COLOR','POINT')
        buf=np.ones((n,h,w,4),dtype='f')
        buf[...,:3]=rgb
        attr.data.foreach_set('color',buf.ravel())
    obj=bpy.data.objects.new(name,m)
    coll.objects.link(obj);m.materials.append(mat)
    GRIDS[name]=dict(obj=obj,shape=(n,h,w),roots=None if roots is None else np.asarray(roots,dtype='f'),loose=loose)
    return obj
def soft(v):v=np.clip(v,0,1);return v*v*(3-2*v)
def noise(x,y,seed):
    r=np.random.default_rng(seed);T=r.random((128,128))
    xx=np.floor(x).astype(int);yy=np.floor(y).astype(int)
    u=soft(x-xx);v=soft(y-yy)
    return (1-u)*((1-v)*T[xx%128,yy%128]+v*T[xx%128,(yy+1)%128])+u*((1-v)*T[(xx+1)%128,yy%128]+v*T[(xx+1)%128,(yy+1)%128])
def sd(x,y):return np.maximum(abs(x)-.226,abs(y)-.176)
def terrain(x,y):
    return -.090+soft(sd(x,y)/.085)*(.013*(noise(x*11,y*11,13)-.5)+.005*(noise(x*43,y*43,43)-.5))
def earth():
    u,v=np.meshgrid(np.linspace(-1.18,1.18,270),np.linspace(-1.,1.9,320),indexing='ij')
    z=terrain(u,v)
    col=(.010,.009,.003)
    m=surface('Dark humus',col,.89)
    mesh_grid('Earth',np.stack((u,v,z),-1)[None],m,field)
def grass():
    rng=np.random.default_rng(753)
    # Tufts with independent directions, length and a correlated green. Distance
    # is measured from the plinth so the stems ease out from under the deck.
    x,y=rng.uniform((-.98,-.78),(.91,1.49),(28700,2)).T
    d=sd(x,y)
    focal=np.hypot(x/.65,y/.66)
    et=rng.random(len(x))
    keep=(d>-.049)&(et < (.13+.87*soft((1.44-focal)*2.8))*(.74+.38*noise(x*21,y*21,4)))
    x=x[keep];y=y[keep]
    ids=np.repeat(np.arange(len(x)),rng.integers(6,13,size=len(x)))
    cx=x[ids];cy=y[ids]
    a=rng.uniform(-pi,pi,len(ids))
    dist=rng.uniform(.0002,.008,len(ids))
    x=cx+np.cos(a)*dist;y=cy+np.sin(a)*dist
    d=sd(x,y)
    ok=(d>-.043)&(np.hypot(abs(x)-.178,abs(y)-.128)>.043)
    ids,cx,cy,a,x,y,d=[q[ok] for q in (ids,cx,cy,a,x,y,d)]
    n=len(x);print('Blades',n,flush=True)
    def rand():return rng.random(n)
    z=terrain(x,y)-.0016
    press=soft((d+.014)/.062)
    growth=.53+.48*noise(cx*13,cy*13,13)+.35*noise(cx*24,cy*24,6)
    H=(.030+.039*rand())*growth
    H*=np.where(rand()<.083,1.58,1.)
    H*=.53+.66*press
    H=np.minimum(H,.024+np.maximum(d+.009,0)*1.58)
    bend=.42+rand()**1.2*1.42
    lift=.025+rand()*.48
    slender=rand()<.5
    width=(.00145+.00157*rand())*np.where(slender,.80,1.25)
    straw=rand()<.019
    theta=a+rng.normal(0,.61,n)
    wind=-.24+1.9*(noise(cx*6,cy*6,14)-.5)
    dx=np.cos(theta)+.55*np.cos(wind);dy=np.sin(theta)+.55*np.sin(wind)
    j=(abs(x)-.226>abs(y)-.176)
    dx+=np.where(j,np.sign(x),0)*.91*(1-press)
    dy+=np.where(j,0,np.sign(y))*.91*(1-press)
    theta=np.arctan2(dy,dx)
    s=np.linspace(0,1,9,dtype='f')[None,:]
    alpha=lift[:,None]+bend[:,None]*s**1.38
    phi=(alpha[:,1:]+alpha[:,:-1])*.5
    ris=np.zeros_like(alpha);travel=np.zeros_like(alpha)
    ris[:,1:]=np.cumsum(np.cos(phi),1)*H[:,None]/8
    travel[:,1:]=np.cumsum(np.sin(phi),1)*H[:,None]/8
    ca=np.cos(theta)[:,None];sa=np.sin(theta)[:,None]
    p=np.stack((x[:,None]+ca*travel,y[:,None]+sa*travel,z[:,None]+ris),-1)
    # Catch approaching tips and turn them aside, without a straight cut line.
    gap=sd(p[:,:,0],p[:,:,1])
    touch=(gap<.003)&(p[:,:,2]>-.065)
    high=np.argmax(touch,axis=1);idx=(high>0)
    p[idx,:,2]=z[idx,None]+ris[idx]*np.minimum(.023/(ris[idx].max(1)+1.e-5),1)[:,None]
    twist=(rng.normal(0,.59,n)[:,None]*s+rng.normal(0,.30,n)[:,None])
    flat=np.stack((-sa+0*s,ca+0*s,np.zeros_like(alpha)),-1)
    up=np.stack((-ca*np.cos(alpha),-sa*np.cos(alpha),np.sin(alpha)),-1)
    across=flat*np.cos(twist[...,None])+up*np.sin(twist[...,None])
    ridge=up*np.cos(twist[...,None])-flat*np.sin(twist[...,None])
    w=width[:,None,None]*.5*(1-s[...,None]**2.1)*(.79+.25*np.sin(s[...,None]*pi))+.000020
    pts=np.stack((p-w*across,p-.35*w*ridge,p+w*across),2)
    warm=noise(cx*14,cy*14,42)*.66+rand()*.34
    tone=.5+noise(cx*8,cy*8,54)*.58+rand()*.40
    rgb=np.array([.009,.074,.044])*(1-warm[:,None])+np.array([.096,.221,.033])*warm[:,None]
    rgb*=tone[:,None]
    rgb[straw]=(.246,.184,.063)
    color=rgb[:,None,None,:]*np.array([.32,.53,.68,.84,.92,.99,1.07,1.20,1.27])[None,:,None,None]*np.array([1,.77,.99])[None,None,:,None]
    color[:,-2:,:,[0,1]]*=1.09
    m=thin(surface('Meadow  /  folded blade',(.08,.15,.02),.47),.47,(1.48,1.3,.79),True)
    bsdf(m).inputs['Specular IOR Level'].default_value=.25
    for i,dn in enumerate(['Near','Far']):
        sub=(np.hypot(x,y)<.525)==(i==0)
        mesh_grid('Fescue  /  '+dn,pts[sub],m,field,color[sub],roots=np.stack((x,y,z),-1)[sub])
    return pts
# Fine vegetation / all distances in metres
def beads(name,centres,radii,material,group,k=1):
    import bmesh
    bm=bmesh.new()
    bmesh.ops.create_icosphere(bm,subdivisions=k,radius=1.)
    bm.verts.index_update()
    xyz=np.array([tuple(v.co) for v in bm.verts])
    tri=np.array([[v.index for v in f.verts] for f in bm.faces])
    bm.free()
    m=bpy.data.meshes.new(name)
    xyzs=np.array(centres)[:,None,:]+xyz[None]*np.array(radii)[:,None,:]
    tris=tri[None]+np.arange(len(centres))[:,None,None]*len(xyz)
    m.vertices.add(xyzs.size//3);m.vertices.foreach_set('co',xyzs.astype('f').ravel())
    m.loops.add(tris.size);m.polygons.add(tris.size//3)
    m.loops.foreach_set('vertex_index',tris.astype('i').ravel())
    m.polygons.foreach_set('loop_start',np.arange(0,tris.size,3,dtype='i'))
    m.polygons.foreach_set('use_smooth',np.ones(tris.size//3,bool))
    m.update(calc_edges=True)
    obj=bpy.data.objects.new(name,m)
    group.objects.link(obj);m.materials.append(material)
    return obj
def dew(pts):
    rng=np.random.default_rng(993)
    p=pts[:,0,1,:]
    x,y=p[:,0],p[:,1]
    # Dew clings to the fold in a blade, near the tip, pooling more in some patches.
    patch=noise(x*17,y*17,21)
    ids=np.flatnonzero((np.hypot(x,y)<.64)&(sd(x,y)>.016)&(rng.random(len(x))<.014+.14*patch**2))
    v=pts[ids]
    j=rng.integers(4,9,len(v))
    c=v[np.arange(len(v)),j,1]
    back=v[np.arange(len(v)),j-1,1]
    w=v[np.arange(len(v)),j,2]-v[np.arange(len(v)),j,0]
    n=np.cross(c-back,w)
    n/=np.linalg.norm(n,axis=1)[:,None]
    n[n[:,2]<0]*=-1
    r=.00032+.00121*rng.random(len(c))**3.3
    c+=n*r[:,None]*.52
    water=surface('Morning dew',(.97,.996,1),.043)
    b=bsdf(water).inputs
    b['Transmission Weight'].default_value=1
    b['IOR'].default_value=1.333
    beads('Dew  /  blade tips',c,r[:,None]*[1,1,.91],water,wet,2)
def stem_lines(name,lines,width,m,loose=1.):
    # Thin three-sided tubes along `lines`, each standing in the ground at its first point.
    lines=np.asarray(lines,dtype='f')
    tangent=np.gradient(lines,axis=1)
    tangent/=np.linalg.norm(tangent,axis=2,keepdims=True)+1e-9
    side=np.cross(tangent,np.array([.37,.21,.9],dtype='f'))
    side/=np.linalg.norm(side,axis=2,keepdims=True)+1e-9
    other=np.cross(tangent,side)
    ring=-np.linspace(0,2*pi,4)
    tube=lines[:,:,None,:]+width*(side[:,:,None,:]*np.cos(ring)[None,None,:,None]+other[:,:,None,:]*np.sin(ring)[None,None,:,None])
    return mesh_grid(name,tube,m,herbs,roots=lines[:,0],loose=loose)
def pearls(name,centres,radii,material,group,rows,cols,roots):
    # Small round bodies as grids: `rows` from pole to pole, `cols` around.
    lat=np.linspace(-pi/2,pi/2,rows)[:,None];lon=-np.linspace(0,2*pi,cols)[None,:]
    unit=np.stack((np.cos(lat)*np.cos(lon),np.cos(lat)*np.sin(lon),np.sin(lat)+0*lon),-1)
    balls=np.asarray(centres)[:,None,None,:]+unit[None]*np.asarray(radii)[:,None,None,:]
    return mesh_grid(name,balls,material,group,roots=roots)
def normalize(v):
    return v/np.linalg.norm(v)
def leaflets():
    rng=random.Random(103)
    # Each trifoliate has a small pale crescent and a folded, heart-shaped tip.
    polies=[];colors=[];stems=[];feet=[]
    for bx,by,amount in [
        (-.32,-.134,16),(-.30,.082,18),(-.257,.12,6),(.32,.022,10),(.257,-.133,9),(.235,-.197,6),
        (.32,.177,12),(.092,-.262,4),(-.168,-.235,8),(-.255,-.245,11),(.28,.34,13),
        (-.44,.095,24),(.17,.246,9),(-.118,.28,21),(-.057,-.309,14),(.45,-.1,18)]:
        for _ in range(amount):
            x,y=rng.gauss(bx,.029),rng.gauss(by,.025)
            if sd(x,y)<.025: continue
            H=rng.uniform(.037,.069)
            tip=np.array([x,y,terrain(x,y)+H])
            phi=rng.uniform(0,2*pi)
            stemDir=np.array([cos(phi),sin(phi),0])
            stems.append([tip-stemDir*.015-[0,0,H+.002],tip-stemDir*.008-[0,0,H*.6],tip])
            normal=normalize(np.array([rng.uniform(-.62,.62),rng.uniform(-.62,.62),1]))
            e=normalize(np.cross(normal,[0,1,0]));f=np.cross(normal,e)
            size=rng.uniform(.0052,.011)
            tint=np.array((rng.uniform(.01,.045),rng.uniform(.085,.16),rng.uniform(.018,.052)))
            for j in range(3):
                ang=phi+j*2.094+rng.uniform(-.12,.12)
                d=cos(ang)*e+sin(ang)*f
                across=np.cross(normal,d)
                s,t=np.meshgrid(np.linspace(.02,1,13),np.linspace(-1,1,9),indexing='ij')
                edge=np.abs(t)
                chord=(s+.028*edge-.105*s**6*np.exp(-(edge/.38)**2))
                wide=.51*(.05+np.sin(.02+s*3.1)**.46)*(1.4-.6*(1-s))
                z=.20*np.sin(pi*s)+.145*edge**1.6+chord*rng.uniform(-.1,.36)
                polies.append(tip+size*(chord[:,:,None]*d+(t*wide)[:,:,None]*across+z[:,:,None]*normal))
                feet.append(stems[-1][0])
                crescent=np.exp(-((s-.60+.16*edge)/.092)**2)*.53
                vein=.13*np.cos((s-.25*edge)*46)+.95
                colors.append((tint+np.array([.091,.131,.059])*crescent[:,:,None])*vein[:,:,None])
    material=thin(surface('Clover  /  silver chevron',(.08,.20,.04),.571),.38,(1.15,1.07,.78),True)
    bsdf(material).inputs['Specular IOR Level'].default_value=.18
    mesh_grid('White clover  /  leaflets',np.array(polies),material,herbs,np.array(colors),roots=np.array(feet))
    stem_lines('Clover petioles',stems,.00039,surface('Clover  /  stems',(.044,.113,.014)))
def bellis():
    # Bellis perennis. Irregular two-tiered ray florets around a dome of tiny pollen tubes.
    rng=random.Random(54)
    stems=[];rays=[];gold=[];seeds=[];rads=[];pollen=[];heads=[];pinks=[];rayFeet=[];seedFeet=[];headFeet=[]
    for x,y,h,scale in [
         (-.311,.112,.083,1.06),(-.282,.089,.063,.74),(-.348,.134,.069,.61),
         (.286,-.099,.071,.80),(.306,-.122,.061,.71),(.435,.218,.086,.68),
         (.241,.231,.067,.85),(.268,.255,.059,.60),
         (-.181,-.232,.063,.92),(-.249,-.225,.055,.7),
         (-.430,.317,.070,.83),(-.449,.325,.072,.64),(-.413,.134,.084,.79),
         (-.13,.346,.084,.69),(.061,.45,.096,.81),(-.16,.636,.095,.93),(-.335,.476,.08,.66),
         (.57,.132,.067,.96),(.55,.163,.086,.72),(.152,-.326,.077,1.05),(.216,-.348,.053,.8)]:
        C=np.array([x,y,terrain(x,y)+h])
        n=normalize(np.array([rng.uniform(-.48,.52),rng.uniform(-.72,.32),1]))
        e=normalize(np.cross(n,[0,1,0]));f=np.cross(n,e)
        R=.0036*scale
        t=np.linspace(0,1,9)[:,None]
        stems.append(C-[0,0,.001*scale]-(1-t)*np.array([rng.uniform(-.02,.02),rng.uniform(-.019,.019),h+.001])+np.sin(pi*t)*[.003,.004,0])
        heads.append(C);headFeet.append(stems[-1][0])
        for i in range(96):
            angle=i*2.399963
            r=sqrt((i+.35)/96.)
            p=C+R*(r*(cos(angle)*e+sin(angle)*f)+n*(.16+.40*sqrt(1-r*r)))
            seeds.append(p);rads.append(np.array([.00038,.00038,.00042])*scale*rng.uniform(.76,1.18));seedFeet.append(stems[-1][0])
        count=rng.randint(31,43)
        for i in range(count):
            theta=2*pi*i/count+rng.uniform(-.041,.041)
            d=cos(theta)*e+sin(theta)*f;side=np.cross(n,d)
            align=rng.uniform(-.28,.12)+.35*(i%2)
            rad=rng.uniform(.0100,.0147)*scale
            t,u=np.meshgrid(np.linspace(.0,1,10),np.linspace(-1,1,5),indexing='ij')
            U=(.28+.72*np.sin((t**1.7)*3.02)**.32)*u*scale*rng.uniform(.00063,.00114)
            L=R*.66+t*(rad-R*.66)-.00029*(abs(u)**2+.43*np.cos(5*u))*t**8
            Z=scale*(.0011*np.sin(t*pi)+.00023*u*u+.00016*np.cos(8*u)*t)+align*t*rad
            rays.append(C+L[...,None]*d+U[...,None]*side+Z[...,None]*n)
            pinks.append(np.array([.83,.784,.68])[None,None,:]-np.array([.13,.44,.30])*rng.uniform(.1,.93)*t[...,None]**5)
            rayFeet.append(stems[-1][0])
    stem_lines('Daisy stems',stems,.00063,surface('Daisy  /  stems',(.067,.135,.026)))
    mat=thin(surface('Petal  /  blush',(.8,.76,.70),.465),.34,(1,.98,.95),True)
    mesh_grid('Daisies  /  rays',np.array(rays),mat,herbs,np.array(pinks),roots=np.array(rayFeet))
    pearls('Daisies  /  discs',heads,[[.00317,.00317,.00123]]*len(heads),surface('Ochre receptacle',(.46,.103,.004)),herbs,7,11,np.array(headFeet))
    pearls('Daisies  /  pollen',seeds,rads,surface('Golden pollen',(.92,.38,.006),.54),herbs,3,5,np.array(seedFeet))
def grasses_in_seed():
    rng=random.Random(107);stems=[];seeds=[];pales=[];feet=[]
    for px,py,n in [(-.352,-.055,6),(.335,.013,4),(-.368,.229,4),(.42,.227,6),(-.29,-.25,4),
                    (.353,.407,6),(-.303,.329,6),(.14,.277,7),(-.136,.403,8),(.40,-.143,5),(.22,-.40,4)]:
        for i in range(n):
            x,y=rng.gauss(px,.021),rng.gauss(py,.026)
            if sd(x,y)<.048:continue
            p=np.array([x,y,terrain(x,y)-.002])
            t=np.linspace(0,1,12)[:,None];height=rng.uniform(.075,.143)
            v=np.array([rng.uniform(-.024,.072),rng.uniform(-.044,.034),-.018])
            stem=p+t*[0,0,height]+v*t**1.75
            stems.append(stem)
            d=normalize(stem[-1]-stem[-2]);u=normalize(np.cross(d,[1,0,0]));w=np.cross(d,u)
            for j in range(rng.randint(12,20)):
                b=stem[-1]-.00105*j*d
                v=sin(j*2.4)*u+cos(j*2.4)*w
                r=np.cross(d,v)
                length=rng.uniform(.0035,.006)
                t,a0=np.meshgrid(np.linspace(0,1,7),np.linspace(0,2*pi,6),indexing='ij')
                ww=.00058*(np.sin(t*pi)**.8+.05)
                seeds.append(b+t[...,None]*(length*d+v*.0017)+ww[...,None]*(r*np.cos(a0[...,None])+v*np.sin(a0[...,None])))
                pales.append(np.array([.29,.266,.086])*rng.uniform(.53,1.2));feet.append(p)
    stem_lines('Vernal grass stems',stems,.000275,surface('Straw  /  olive',(.112,.135,.033)))
    m=thin(surface('Vernal  /  spikelet',(.11,.13,.02)),.31,(1.12,1.07,.82),True)
    mesh_grid('Vernal grass  /  panicles',np.array(seeds),m,herbs,np.array(pales)[:,None,None,:],roots=np.array(feet))

def engine(samples):
    # Cycles on the GPU, and the stills' own way of turning light into display colours.
    S.render.engine='CYCLES'
    prefs=bpy.context.preferences.addons['cycles'].preferences
    prefs.compute_device_type='METAL';prefs.refresh_devices()
    for dev in prefs.devices:dev.use=(dev.type=='METAL')
    S.cycles.device='GPU' if any(d.use for d in prefs.devices) else 'CPU'
    c=S.cycles
    c.samples=samples
    c.max_bounces=7;c.diffuse_bounces=3;c.glossy_bounces=4;c.transmission_bounces=6
    c.sample_clamp_indirect=6
    S.view_settings.view_transform='AgX'
    S.view_settings.look='AgX - Medium High Contrast'
    S.view_settings.exposure=.13
def render():
    engine(N)
    S.render.filter_size=1.38
    c=S.cycles
    c.use_denoising=True;c.denoiser='OPENIMAGEDENOISE'
    c.use_adaptive_sampling=True;c.adaptive_threshold=.016 if a.final else .045
    c.adaptive_min_samples=12 if a.final else 4
    S.render.resolution_x=W;S.render.resolution_y=int(W*9/16);S.render.resolution_percentage=100
    S.render.image_settings.file_format='PNG';S.render.image_settings.color_depth='8'
    S.render.image_settings.color_mode='RGB'
    S.render.use_persistent_data=True
    S.camera=cams['Side']
    S['Project']='Record Player  /  First Light'
    S['Camera guide']='01 Top and 02 Side keep the full deck in frame. 03 Meadow is a low view. 04 Detail is a close-up.'
    for mt in bpy.data.materials:
        n=mt.node_tree and next((n for n in mt.node_tree.nodes if n.type=='BSDF_PRINCIPLED'),None)
        if n: mt.diffuse_color=n.inputs['Base Color'].default_value
    for ob in deck.objects: ob.select_set(False)
    bpy.context.view_layer.update()
    if a.save:
        bpy.data.orphans_purge(do_recursive=True)
        for img in bpy.data.images:
            if img.source=='FILE' and img.users and not img.packed_file:img.pack()
        bpy.context.preferences.filepaths.save_version=0
        S.render.filepath='//re-render/'
        for sc in bpy.data.screens:
            for area in sc.areas:
                if area.type=='VIEW_3D':
                    view=area.spaces.active;view.overlay.show_overlays=False
                    view.region_3d.view_distance=1.0;view.region_3d.view_perspective='CAMERA'
                    view.region_3d.view_camera_zoom=9.;view.clip_start=.006
                    view.shading.color_type='MATERIAL'
        assert bpy.ops.wm.save_as_mainfile(filepath=str(ROOT/'First Light.blend'),compress=True)=={'FINISHED'}
    for name in a.views.split(','):
        cam=cams[name]
        S.camera=cam
        bpy.context.view_layer.update()
        S.render.filepath=str((ROOT if a.final else WORK)/((('First Light' if a.final else a.name)+' - '+name)+'.png'))
        print("Rendering",S.render.filepath,flush=True)
        assert bpy.ops.render.render(write_still=True)=={'FINISHED'}
SHEEN=.3
def bake(samples):
    # Path-traces, with the deck in place, the light that leaves every point of every plant and of the earth.
    # Scene-linear, by grid name. The sheen can only be baked as seen from straight above each surface, which is
    # far more than the app's cameras see of it looking down into the grass; SHEEN is the share that brings the
    # app's Side and Top views to the brightness of the stills.
    engine(samples)
    S.cycles.use_adaptive_sampling=False
    S.render.bake.target='VERTEX_COLORS'
    S.render.bake.view_from='ABOVE_SURFACE'
    lit={}
    for name,g in GRIDS.items():
        ob=g['obj'];me=ob.data
        for o in bpy.context.view_layer.objects:o.select_set(False)
        ob.select_set(True);bpy.context.view_layer.objects.active=ob
        t=time.time();total=0
        for layer,passes,share in (('light',{'DIRECT','INDIRECT','DIFFUSE','TRANSMISSION','EMIT'},1.),('sheen',{'DIRECT','INDIRECT','GLOSSY'},SHEEN)):
            me.color_attributes.new(layer,'FLOAT_COLOR','POINT')
            me.color_attributes.active_color=me.color_attributes[layer]
            assert bpy.ops.object.bake(type='COMBINED',pass_filter=passes,target='VERTEX_COLORS')=={'FINISHED'}
            buf=np.empty(len(me.vertices)*4,dtype='f')
            me.color_attributes[layer].data.foreach_get('color',buf)
            total=total+share*buf.reshape(*g['shape'],4)[...,:3]
        lit[name]=total
        print('Baked %-28s %8d points in %5.1f s, mean %.4f'%(name,len(me.vertices),time.time()-t,total.mean()),flush=True)
    return lit
def display(rgb):
    # Scene-linear light as the stills show it, 0...1: through the scene's own view, look and exposure.
    count=len(rgb);w=4096;h=(count+w-1)//w
    buf=np.ones((w*h,4),dtype='f');buf[:count,:3]=rgb
    image=bpy.data.images.new('light',w,h,alpha=False,float_buffer=True)
    image.pixels.foreach_set(buf.ravel())
    fmt=S.render.image_settings
    fmt.file_format='PNG';fmt.color_depth='16';fmt.color_mode='RGB';fmt.compression=0
    path=str(WORK/'light.png')
    image.save_render(path,scene=S)
    shown=bpy.data.images.load(path);shown.colorspace_settings.name='Non-Color'
    out=np.empty(w*h*4,dtype='f');shown.pixels.foreach_get(out)
    bpy.data.images.remove(image);bpy.data.images.remove(shown)
    return out.reshape(-1,4)[:count,:3]
def app(v):
    # The app's axes: x right, y up, z toward the viewer.
    v=np.asarray(v,dtype='f')
    return np.stack((v[...,0],v[...,2],-v[...,1]),-1)
def canopy():
    # A soft roof over the grass, one grid: how high the grass stands at each place. The app blurs by it in the
    # close views, in place of four million triangles.
    earth=GRIDS['Earth']['obj'].data
    co=np.empty(len(earth.vertices)*3,dtype='f');earth.vertices.foreach_get('co',co);co=co.reshape(-1,3)
    cell=.015;lo=co[:,:2].min(0);hi=co[:,:2].max(0)
    xs=np.arange(lo[0],hi[0]+cell,cell);ys=np.arange(lo[1],hi[1]+cell,cell)
    X,Y=np.meshgrid(xs,ys,indexing='ij')
    top=terrain(X,Y).astype('f')
    for name,g in GRIDS.items():
        if not name.startswith('Fescue'):continue
        me=g['obj'].data;n,h,w=g['shape']
        p=np.empty(n*h*w*3,dtype='f');me.vertices.foreach_get('co',p)
        p=p.reshape(n,h,w,3)[:,h//2:h*3//4+1,w//2].reshape(-1,3)
        ix=np.clip(np.round((p[:,0]-lo[0])/cell).astype(int),0,len(xs)-1)
        iy=np.clip(np.round((p[:,1]-lo[1])/cell).astype(int),0,len(ys)-1)
        np.maximum.at(top,(ix,iy),p[:,2])
    for _ in range(2):
        pad=np.pad(top,1,mode='edge')
        top=sum(pad[a:a+top.shape[0],b:b+top.shape[1]] for a in range(3) for b in range(3))/9
    return np.stack((X,Y,top),-1)[None].astype('f')
def planes(q):
    # Every value's low byte, then every value's high byte: the high ones are nearly all alike and pack to nothing.
    return np.ascontiguousarray(q.reshape(-1).view('u1').reshape(-1,q.dtype.itemsize).T).tobytes()
def export(folder):
    # `meadow.bin`: "MDW2", the length of a JSON header, the header, then the arrays it points into, deflated
    # (raw, RFC 1951). Offsets are from the first byte of the arrays, each a multiple of 4. All in the app's axes.
    #
    # Each group is `count` grids of `rows` x `cols` points; `low` and `high` box it in. Its role is "plants" (they
    # sway, by `loose`), "ground" (drawn, never moves), "roof" (never drawn: the height of the grass, for the blur)
    # or "shade" (leaves out of frame between the sun and the deck: fans of 2 x 9 points, a centre and its rim).
    # Per grid: where its plant stands (`roots`, 3 float32) and how tall the plant is (`heights`, float32).
    # Per point: its place from there (`positions`, 3 int16 times `scale` metres) and its display colour
    # (`colours`, 3 bytes sRGB; none for a roof).
    #
    # Places are stored as differences, which pack far smaller: each point from the one before it across its row,
    # then each row from the row before it, twice over. Low bytes first, then high bytes. Colours are stored as each
    # row's difference from the row before it: all the reds, then the greens, then the blues.
    lit=bake(a.samples or 96)
    names=list(GRIDS)
    shown=display(np.concatenate([lit[k].reshape(-1,3) for k in names]))
    blob=bytearray()
    def put(values):
        at=len(blob);blob.extend(values if isinstance(values,bytes) else values.tobytes());blob.extend(b'\0'*(-len(blob)%4))
        return at
    def group(name,role,co,roots,loose,colour,tall=None):
        n,h,w,_=co.shape
        if tall is None:tall=np.maximum(co[...,2].reshape(n,-1).max(1)-roots[:,2],.001)
        rel=app(co)-app(roots)[:,None,None,:]
        # A fortieth of a millimetre is finer than any view shows; the one-grid groups span metres and take what fits.
        scale=max(float(np.abs(rel).max()/32767),2.5e-5 if n>1 else 0)
        q=np.round(rel/scale).astype('<i2')
        q[:,:,1:]=q[:,:,1:]-q[:,:,:-1].copy()
        for _ in range(2):q[:,1:]=q[:,1:]-q[:,:-1].copy()
        q[:,1]=q[:,1]+q[:,0]          # the second pass starts a row later: put row 1 back to a single difference
        entry=dict(name=name,role=role,count=n,rows=h,cols=w,scale=scale,loose=loose,
            low=[float(v) for v in app(co).reshape(-1,3).min(0)],high=[float(v) for v in app(co).reshape(-1,3).max(0)],
            roots=put(app(roots).astype('<f4')),heights=put(tall.astype('<f4')),positions=put(planes(q)),colours=-1)
        if colour is not None:
            c=(np.clip(colour,0,1)*255+.5).astype('u1').reshape(n,h,w,3)
            c[:,1:]=c[:,1:]-c[:,:-1].copy()
            entry['colours']=put(np.ascontiguousarray(c.reshape(-1,3).T).tobytes())
        return entry
    # A plant is every grid that stands on one root: a daisy's stem, rays, disc and pollen. Its height is that of
    # its tallest part, so the breeze leans all of it as one.
    places={};plant={}
    for name in names:
        g=GRIDS[name];n,h,w=g['shape'];me=g['obj'].data
        co=np.empty(n*h*w*3,dtype='f');me.vertices.foreach_get('co',co);places[name]=co.reshape(n,h,w,3)
        if g['roots'] is None:continue
        tall=places[name][...,2].reshape(n,-1).max(1)-g['roots'][:,2]
        for key,t in zip(map(bytes,g['roots']),tall):plant[key]=max(plant.get(key,.001),float(t))
    groups=[];first=0
    for name in names:
        g=GRIDS[name];n,h,w=g['shape'];co=places[name]
        still=g['roots'] is None
        roots=np.tile(np.array([[0,0,-.09]],dtype='f'),(n,1)) if still else g['roots']
        tall=None if still else np.array([plant[key] for key in map(bytes,g['roots'])],dtype='f')
        groups.append(group(name,'ground' if still else 'plants',co,roots,0. if still else g['loose'],shown[first:first+n*h*w],tall))
        first+=n*h*w
    groups.append(group('Grass roof','roof',canopy(),np.array([[0,0,-.09]],dtype='f'),0.,None))
    groups.append(group('Alder leaves','shade',SHADE[0],SHADE[0][:,0,0],0.,None))
    sun=bpy.data.objects['First sun']
    packed=zlib.compressobj(9,zlib.DEFLATED,-15)
    packed=packed.compress(bytes(blob))+packed.flush()
    header=json.dumps(dict(groups=groups,length=len(blob),
        sunToward=[float(q) for q in app(np.array(sun.location)/np.linalg.norm(sun.location))],
        sunColour=list(sun.data.color))).encode()
    header+=b' '*(-len(header)%4)
    folder.mkdir(parents=True,exist_ok=True)
    with open(folder/'meadow.bin','wb') as f:
        f.write(b'MDW2'+struct.pack('<I',len(header))+header+packed)
    print('Wrote',folder/'meadow.bin',(8+len(header)+len(packed))//1024,'KB;',sum(g['count']*g['rows']*g['cols'] for g in groups),'points',flush=True)
build_player()
cams={
    'Top':make_camera('01  ·  Top',(0,0,1.122914),(0,0,0),20.7,11,(0,0,.022)),
    'Side':make_camera('02  ·  Side',(.41946,-.89953,.94753),(0,0,-.045),20.,15,(0,0,.014)),
    'Detail':make_camera('04  ·  Edge of the meadow',(-.503,-.512,.201),(-.169,-.102,.0),20.2,5.8,(-.176,-.132,.013)),
    'Meadow':make_camera('03  ·  Meadow',(-.788,-1.60,.73),(-.001,0,-.029),14.15,4.8,(0,-.076,.018)),
}
earth()
points=grass()
if a.stills:dew(points)
leaflets()
bellis()
grasses_in_seed()
del points
light()
if a.export:export(Path(a.export))
elif a.stills:render()
else:print('Nothing asked for: give --export <folder> or --stills')
