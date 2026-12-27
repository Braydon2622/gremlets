"""Builds the Blender file and the preview renders from the STL parts."""
import bpy, math, os, sys, json
from mathutils import Vector, Matrix
HERE = os.path.dirname(os.path.abspath(__file__)); OUT = os.path.join(HERE, "out")
SHOT = os.environ.get("SHOT", "all"); RX = int(os.environ.get("RX", "1400")); RY = int(os.environ.get("RY", "950")); SAMP = int(os.environ.get("S", "64"))
SAVE = os.environ.get("SAVE", "")

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.unit_settings.system = 'METRIC'; sc.unit_settings.scale_length = 0.001; sc.unit_settings.length_unit = 'MILLIMETERS'
sc.render.engine = 'CYCLES'; sc.cycles.samples = SAMP; sc.cycles.use_denoising = True
sc.render.resolution_x, sc.render.resolution_y = RX, RY
sc.view_settings.view_transform = 'AgX'; sc.view_settings.look = 'AgX - Medium High Contrast'

def mat(name, col, rough=0.5, metal=0.0, coat=0.0):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value = (*col, 1); b.inputs['Roughness'].default_value = rough; b.inputs['Metallic'].default_value = metal
    if coat: b.inputs['Coat Weight'].default_value = coat
    return m
MOSS = mat('Moss PLA', (0.42, 0.58, 0.40), 0.62); CREAM = mat('Cream PLA', (0.90, 0.87, 0.80), 0.6); HONEY = mat('Honey PLA', (0.95, 0.70, 0.25), 0.5)
KNOB = mat('Black aluminium', (0.035, 0.035, 0.04), 0.3, 1.0); PCB = mat('PCB', (0.03, 0.03, 0.035), 0.4); BATT = mat('Battery', (0.75, 0.76, 0.78), 0.35, 0.6)
DESK = mat('Desk', (0.55, 0.42, 0.30), 0.55); MON = mat('Monitor', (0.06, 0.06, 0.07), 0.35); WALL = mat('Wall', (0.86, 0.85, 0.82), 0.9)
scr = bpy.data.materials.new('Screen'); scr.use_nodes = True; nt = scr.node_tree; nt.nodes.clear()
tex = nt.nodes.new('ShaderNodeTexImage'); tex.image = bpy.data.images.load(os.path.join(HERE, 'screen.png')); tex.interpolation = 'Closest'
em = nt.nodes.new('ShaderNodeEmission'); em.inputs['Strength'].default_value = 2.2; o = nt.nodes.new('ShaderNodeOutputMaterial')
nt.links.new(tex.outputs['Color'], em.inputs['Color']); nt.links.new(em.outputs[0], o.inputs['Surface'])
glow = bpy.data.materials.new('Monitor glow'); glow.use_nodes = True; g = glow.node_tree; g.nodes.clear()
ge = g.nodes.new('ShaderNodeEmission'); ge.inputs['Color'].default_value = (0.55, 0.68, 0.85, 1); ge.inputs['Strength'].default_value = 1.2
go = g.nodes.new('ShaderNodeOutputMaterial'); g.links.new(ge.outputs[0], go.inputs['Surface'])

def coll(name):
    c = bpy.data.collections.new(name); sc.collection.children.link(c); return c

def imp(name, m, c, smooth=True):
    bpy.ops.wm.stl_import(filepath=os.path.join(OUT, name + ".stl"))
    ob = bpy.context.selected_objects[0]; ob.name = name
    for cc in ob.users_collection: cc.objects.unlink(ob)
    c.objects.link(ob); ob.data.materials.append(m)
    if smooth:
        bpy.context.view_layer.objects.active = ob
        ob.data.shade_auto_smooth(angle=math.radians(35)) if hasattr(ob.data, 'shade_auto_smooth') else None
        try:
            bpy.ops.object.select_all(action='DESELECT'); ob.select_set(True); bpy.ops.object.shade_auto_smooth(angle=math.radians(35))
        except Exception: pass
    return ob

def knob(c):
    bpy.ops.mesh.primitive_cylinder_add(radius=10, depth=12.5, location=(-4.4, 0, 1.0 + 6.25), vertices=128)
    k = bpy.context.object; k.name = "knob (20mm aluminium)"
    for cc in k.users_collection: cc.objects.unlink(k)
    c.objects.link(k); k.data.materials.append(KNOB)
    bev = k.modifiers.new('bev', 'BEVEL'); bev.width = 0.8; bev.segments = 3; bev.limit_method = 'ANGLE'
    # knurl rings
    for i in range(3):
        bpy.ops.mesh.primitive_torus_add(major_radius=10.02, minor_radius=0.18, location=(-4.4, 0, 4.0 + i * 3.0))
        r = bpy.context.object
        for cc in r.users_collection: cc.objects.unlink(r)
        c.objects.link(r); r.data.materials.append(PCB); r.parent = k; r.matrix_parent_inverse = k.matrix_world.inverted()
    bpy.ops.object.shade_smooth()
    return k

def screen_plane(c):
    bpy.ops.mesh.primitive_plane_add(size=1, location=(30.39, -0.09, -2.76))
    p = bpy.context.object; p.name = "screen image"; p.scale = (24.9, 14.0, 1)
    for cc in p.users_collection: cc.objects.unlink(p)
    c.objects.link(p); p.data.materials.append(scr)
    # dark glass around the picture
    bpy.ops.mesh.primitive_plane_add(size=1, location=(30.39, -0.09, -2.78))
    q = bpy.context.object; q.scale = (31, 17.5, 1); q.data.materials.append(PCB)
    for cc in q.users_collection: cc.objects.unlink(q)
    c.objects.link(q)
    return [p, q]

# ------------------------------------------------ the device (assembled), parented to an empty so it can be posed
dev_c = coll("Gremlets Keypad (assembled)")
bpy.ops.object.empty_add(location=(0, 0, 0)); DEV = bpy.context.object; DEV.name = "DEVICE"
for cc in DEV.users_collection: cc.objects.unlink(DEV)
dev_c.objects.link(DEV)
dev_parts = [imp("case_top", MOSS, dev_c), imp("case_back", CREAM, dev_c), imp("buttons_in_place", HONEY, dev_c), knob(dev_c)] + screen_plane(dev_c)
ref_c = coll("Electronics (reference, from Adafruit CAD)")
refs = [imp("_ref_feather", PCB, ref_c, False), imp("_ref_encoder", PCB, ref_c, False), imp("_ref_battery", BATT, ref_c, False)]
for o in dev_parts + refs:
    o.parent = DEV

hold_c = coll("Holders")
dock = imp("desk_dock", CREAM, hold_c); clips = {g: imp(f"monitor_clip_{g}mm", CREAM, hold_c) for g in (7, 15, 25)}
print_c = coll("Print files (laid out for printing)")
btn3 = imp("buttons_x3", HONEY, print_c)

# ------------------------------------------------ world, lights, camera helpers
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs['Color'].default_value = (0.92, 0.92, 0.94, 1); w.node_tree.nodes['Background'].inputs['Strength'].default_value = 0.5
def light(loc, energy, size, rot):
    bpy.ops.object.light_add(type='AREA', location=loc); l = bpy.context.object; l.data.energy = energy; l.data.size = size; l.rotation_euler = rot; return l
L1 = light((-160, -200, 260), 2.6e5, 260, (math.radians(40), 0, math.radians(-38)))
L2 = light((220, 40, 160), 7e4, 180, (math.radians(62), 0, math.radians(105)))
L3 = light((0, 220, 120), 5e4, 200, (math.radians(-60), 0, math.radians(180)))
bpy.ops.object.camera_add(); CAM = bpy.context.object; sc.camera = CAM; CAM.data.clip_end = 8000
def aim(loc, target, lens):
    CAM.location = loc; CAM.data.lens = lens
    CAM.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()

floor_ob = None
def floor(z, m=DESK):
    global floor_ob
    if floor_ob: bpy.data.objects.remove(floor_ob)
    bpy.ops.mesh.primitive_plane_add(size=3000, location=(0, 0, z)); floor_ob = bpy.context.object; floor_ob.data.materials.append(m)

def show(objs_visible):
    for o in bpy.data.objects:
        if o.type in ('MESH', 'EMPTY') and o is not floor_ob:
            o.hide_render = o not in objs_visible
dev_all = [DEV] + dev_parts + [ch for k in dev_parts for ch in k.children]

def render(name):
    sc.render.filepath = os.path.join(OUT, name + ".png"); bpy.ops.render.render(write_still=True); print("rendered", name)

def pose_device(M):
    DEV.matrix_world = M

info = json.load(open(os.path.join(OUT, "dock.json")))
DOCK_M = Matrix.Translation((0, 0, info["dock_lift"])) @ Matrix.Rotation(math.radians(info["dock_tilt"]), 4, 'X')

if SHOT in ("all", "hero"):
    pose_device(DOCK_M); show(dev_all + [dock]); floor(0)
    for r in refs: r.hide_render = True
    aim((-95, -205, 150), (18, 4, 22), 52); render("render_dock")

if SHOT in ("all", "top"):
    pose_device(Matrix.Translation((0, 0, 20.3))); show(dev_all); floor(0, WALL)
    for r in refs: r.hide_render = True
    aim((8, -150, 210), (8, 0, 14), 50); render("render_top")

if SHOT in ("all", "back"):
    pose_device(Matrix.Translation((0, 0, 20.3 + 13.5)) @ Matrix.Rotation(math.radians(180), 4, 'X') @ Matrix.Translation((0, 0, 0)))
    DEV.matrix_world = Matrix.Translation((0, 0, 13.6)) @ Matrix.Rotation(math.radians(180), 4, 'X')
    show(dev_all); floor(0, WALL)
    for r in refs: r.hide_render = True
    aim((70, -170, 150), (8, 0, 4), 52); render("render_back")

if SHOT in ("all", "exploded"):
    floor(-60, WALL); DEV.matrix_world = Matrix.Identity(4)
    top, back, btns, kn = dev_parts[0], dev_parts[1], dev_parts[2], dev_parts[3]
    offs = {top: 34, btns: 46, kn: 70, dev_parts[4]: 34, dev_parts[5]: 34, refs[0]: 12, refs[1]: 4, refs[2]: -14, back: -34}
    for o, dz in offs.items(): o.location.z += dz
    show(dev_all + refs)
    aim((-120, -230, 170), (8, 0, 4), 50); render("render_exploded")
    for o, dz in offs.items(): o.location.z -= dz

if SHOT in ("all", "clip"):
    ci = json.load(open(os.path.join(OUT, "clip_15.json")))
    Mclip = Matrix.Rotation(math.radians(ci["tilt"]), 4, 'X')
    DEV.matrix_world = Mclip
    # a monitor under the clip
    zt, yf, yb = ci["z_under"], ci["y_front"], ci["y_back"]
    bpy.ops.mesh.primitive_cube_add(size=1, location=(15, (yf + yb) / 2, zt - 110)); mon = bpy.context.object
    mon.scale = (520, yb - yf, 220); mon.data.materials.append(MON)
    bev = mon.modifiers.new('b', 'BEVEL'); bev.width = 2; bev.segments = 3
    bpy.ops.mesh.primitive_plane_add(size=1, location=(15, yf - 0.05, zt - 120), rotation=(math.radians(90), 0, 0)); gl = bpy.context.object
    gl.scale = (500, 190, 1); gl.data.materials.append(glow)
    show(dev_all + [clips[15], mon, gl]); floor(-2000, WALL)
    for r in refs: r.hide_render = True
    aim((-110, -250, 75), (15, 8, -8), 46); render("render_monitor_clip")
    bpy.data.objects.remove(mon); bpy.data.objects.remove(gl)

if SAVE:
    # leave the file in a tidy state: device sitting in the dock, everything visible
    DEV.matrix_world = DOCK_M
    for o in bpy.data.objects: o.hide_render = False
    for g, cobj in clips.items():
        cobj.location.x = 160 + (g - 7) * 6; cobj.location.y = 0
    btn3.location = (-80, -60, 0)
    if floor_ob: bpy.data.objects.remove(floor_ob)
    aim((-95, -205, 150), (18, 4, 22), 52)
    bpy.ops.wm.save_as_mainfile(filepath=SAVE)
    print("saved", SAVE)
