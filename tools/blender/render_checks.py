"""Check renders of a vehicle model.

Builds the model from its script in this folder, adds a ground, a sky and a sun,
and renders named views with Cycles on the processor, so it works on a machine
without a graphics card. Nothing here is part of the model.

    python tools/blender/render_checks.py warden out/vehicles front34 chase side top

Needs Blender's Python module (pip install bpy==5.2.5) or Blender's own Python.
With no views named it renders the three standard ones: front34, chase, side.
"""

import importlib
import math
import os
import sys
import time

import bpy
from mathutils import Vector

# name: (kind, camera position, target, lens in mm or orthographic width in m, direction the sun shines)
# Blender axes as in the model scripts: nose +Y, up +Z, the car's right-hand side +X.
VIEWS = {
    'front34': ('PERSP', (3.4, 5.6, 1.7), (0.0, 0.2, 0.62), 42.0, (-0.45, -0.55, -0.70)),
    'rear34': ('PERSP', (3.2, -7.0, 2.0), (0.0, -0.3, 0.62), 50.0, (-0.50, 0.50, -0.70)),
    'side': ('ORTHO', (12.0, -0.1, 0.80), (0.0, -0.1, 0.80), 5.6, (-0.60, -0.25, -0.75)),
    'chase': ('PERSP', (0.0, -8.55, 2.0), (0.0, 0.0, 0.9), 28.0, (-0.35, 0.55, -0.75)),
    'top': ('TOP', (0.0, -0.1, 12.0), (0.0, -0.1, 0.0), 5.6, (-0.3, -0.3, -0.9)),
    'nose': ('PERSP', (1.75, 3.85, 1.15), (0.40, 2.05, 0.60), 50.0, (-0.45, -0.55, -0.70)),
    'tail': ('PERSP', (1.75, -4.15, 1.25), (0.35, -2.2, 0.72), 50.0, (-0.50, 0.50, -0.70)),
    'arch': ('PERSP', (2.9, 2.3, 0.75), (0.9, 1.35, 0.45), 50.0, (-0.60, -0.25, -0.75)),
    'cabin': ('PERSP', (1.3, 2.6, 1.9), (0.1, 0.1, 1.0), 50.0, (-0.45, -0.55, -0.70)),
    'front': ('ORTHO', (0.0, 12.0, 0.75), (0.0, 0.0, 0.75), 2.9, (-0.3, -0.6, -0.74)),
    'rear': ('ORTHO', (0.0, -12.0, 0.75), (0.0, 0.0, 0.75), 2.9, (-0.3, 0.6, -0.74)),
}
STANDARD = ['front34', 'chase', 'side']


def rig(scene, model):
    """Ground, sky, sun and camera. Returns the camera and the sun."""
    world = bpy.data.worlds.new('check_world')
    scene.world = world
    try:
        world.use_nodes = True
    except Exception:
        pass
    nt = world.node_tree
    bg = [n for n in nt.nodes if n.type == 'BACKGROUND'][0]
    coord = nt.nodes.new('ShaderNodeTexCoord')
    sep = nt.nodes.new('ShaderNodeSeparateXYZ')
    half = nt.nodes.new('ShaderNodeMath')
    half.operation = 'MULTIPLY_ADD'
    half.inputs[1].default_value = 0.5
    half.inputs[2].default_value = 0.5
    ramp = nt.nodes.new('ShaderNodeValToRGB')
    cr = ramp.color_ramp                       # dark below the horizon, a pale band on it, grey-blue above
    cr.elements[0].position = 0.0
    cr.elements[0].color = (0.20, 0.20, 0.21, 1.0)
    cr.elements[1].position = 1.0
    cr.elements[1].color = (0.52, 0.60, 0.72, 1.0)
    cr.elements.new(0.497).color = (0.20, 0.20, 0.21, 1.0)
    cr.elements.new(0.503).color = (0.90, 0.92, 0.94, 1.0)
    nt.links.new(coord.outputs[0], sep.inputs[0])
    nt.links.new(sep.outputs[2], half.inputs[0])
    nt.links.new(half.outputs[0], ramp.inputs[0])
    nt.links.new(ramp.outputs[0], bg.inputs[0])
    bg.inputs[1].default_value = 1.0

    sun_data = bpy.data.lights.new('check_sun', 'SUN')
    sun_data.energy = 3.2
    sun_data.angle = math.radians(6.0)
    sun = bpy.data.objects.new('check_sun', sun_data)
    scene.collection.objects.link(sun)

    ground_mesh = bpy.data.meshes.new('check_ground')
    s = 80.0
    ground_mesh.from_pydata([(-s, -s, -0.001), (s, -s, -0.001), (s, s, -0.001), (-s, s, -0.001)], [], [(0, 1, 2, 3)])
    ground_mat = model.make_material('trim_black').copy()
    ground_mat.name = 'check_ground'
    bsdf = [n for n in ground_mat.node_tree.nodes if n.type == 'BSDF_PRINCIPLED'][0]
    bsdf.inputs['Base Color'].default_value = (0.20, 0.20, 0.21, 1.0)
    bsdf.inputs['Roughness'].default_value = 0.92
    ground_mesh.materials.append(ground_mat)
    scene.collection.objects.link(bpy.data.objects.new('check_ground', ground_mesh))

    cam = bpy.data.objects.new('check_cam', bpy.data.cameras.new('check_cam'))
    scene.collection.objects.link(cam)
    scene.camera = cam

    r = scene.render
    r.engine = 'CYCLES'
    scene.cycles.device = 'CPU'
    scene.cycles.use_adaptive_sampling = False
    scene.cycles.max_bounces = 4
    scene.cycles.use_denoising = True
    try:
        scene.cycles.denoiser = 'OPENIMAGEDENOISE'
    except Exception:
        scene.cycles.use_denoising = False
    r.image_settings.file_format = 'PNG'
    r.film_transparent = False
    return cam, sun


def shoot(scene, cam, sun, name, path, size=(1280, 720), samples=24):
    kind, pos, target, lens, sun_dir = VIEWS[name]
    r = scene.render
    r.resolution_x, r.resolution_y, r.resolution_percentage = size[0], size[1], 100
    scene.cycles.samples = samples
    data = cam.data
    cam.location = pos
    if kind == 'TOP':
        data.type = 'ORTHO'
        data.ortho_scale = lens
        cam.rotation_euler = (0.0, 0.0, -math.pi / 2.0)
    else:
        cam.rotation_euler = (Vector(target) - Vector(pos)).to_track_quat('-Z', 'Y').to_euler()
        data.type = 'ORTHO' if kind == 'ORTHO' else 'PERSP'
        if kind == 'ORTHO':
            data.ortho_scale = lens
        else:
            data.lens = lens
    data.clip_start, data.clip_end = 0.1, 300.0
    sun.rotation_euler = Vector(sun_dir).normalized().to_track_quat('-Z', 'Y').to_euler()
    r.filepath = path
    bpy.ops.render.render(write_still=True)


def main(argv):
    if len(argv) < 2:
        sys.exit(__doc__)
    name, out_dir, views = argv[0], argv[1], argv[2:] or STANDARD
    unknown = [v for v in views if v not in VIEWS]
    if unknown:
        sys.exit('unknown view: %s (known: %s)' % (', '.join(unknown), ', '.join(VIEWS)))
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    model = importlib.import_module(name)
    t0 = time.time()
    objects = model.build_scene()
    print('%s: %d objects, %d triangles, built in %.1f s' % (
        name, len(objects), sum(len(o.data.polygons) for o in objects.values()), time.time() - t0))
    scene = bpy.context.scene
    cam, sun = rig(scene, model)
    os.makedirs(out_dir, exist_ok=True)
    for view in views:
        t1 = time.time()
        path = os.path.join(os.path.abspath(out_dir), '%s_%s.png' % (name, view))
        shoot(scene, cam, sun, view, path)
        print('%s in %.1f s' % (path, time.time() - t1))


if __name__ == '__main__':
    main(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:])
