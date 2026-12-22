# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""One cube walking into a linear fog and back.

    mojo run --num-threads 1 -I . examples/fog.mojo [path.png]

The cube is the only mesh. As it recedes it takes the fog color. That is
`scene.fog`, mixed after shading, in linear light.
"""

from tools._example_output import (
    example_destination,
    fill_and_key,
    gallery_camera,
    write_example,
)

from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.clock import Clock
from core.fog import linear_fog
from core.object3d import NodeId, Object3D
from core.scene import Scene
from geometries.box import cube
from materials.material import Material
from math.vector3 import Vector3
from objects.mesh import Mesh
from render.framebuffer import Color, Framebuffer
from renderers.renderer import Renderer, available_workers
from std.math import cos, pi
from units.si import Angle, DEGREE, Length, METER

comptime DEFAULT_OUTPUT = "out/fog.png"
comptime WIDTH = 240
comptime HEIGHT = 180
comptime FRAMES = 36
comptime DELAY_MS = 55


def frame_at(
    renderer: Renderer,
    camera: PerspectiveCamera,
    assets: Assets,
    mut scene: Scene,
    node: NodeId,
    depth: Float32,
) raises -> Framebuffer:
    """Place the cube at `depth` meters in front of the origin and render.

    Args:
        renderer: The renderer to draw with.
        camera: The camera to view through.
        assets: The geometry and materials.
        scene: The persistent scene, edited in place.
        node: The cube's node.
        depth: How far along -z the cube sits, in meters.

    Returns:
        The rendered frame.

    Raises:
        Error: If the scene or the render is invalid.
    """
    scene.node(node).set_position(0, 0, -depth)
    scene.update()
    return renderer.render(scene, assets, camera)


def main() raises:
    var destination = example_destination(String(DEFAULT_OUTPUT))

    var fog_color = Color(160, 170, 190)
    var renderer = Renderer(WIDTH, HEIGHT, workers=available_workers())
    renderer.set_background(fog_color)

    var assets = Assets()
    var block = assets.geometries.add(cube(Length(0.9, METER)))
    var paint = assets.materials.add(Material(Color(255, 140, 40)))

    var scene = Scene()
    var node = scene.add(Object3D())
    scene.add_mesh(Mesh(block, paint, node))
    scene.fog = linear_fog(fog_color, Length(3.0, METER), Length(14.0, METER))

    fill_and_key(
        scene,
        0.5,
        0.8,
        0.6,
        Color(255, 255, 255),
        0.94,
        Color(255, 255, 255),
        2.36,
    )

    var camera = gallery_camera(
        WIDTH,
        HEIGHT,
        Vector3(0, 0.4, 4.5),
        Vector3(0, 0, -6),
        field_of_view=Angle(40.0, DEGREE),
        near=Length(0.1, METER),
        far=Length(40.0, METER),
    )

    var frame_clock = Clock()
    frame_clock.start()
    var frames = List[Framebuffer]()
    for index in range(FRAMES):
        var turn = Float32(2) * Float32(pi) * Float32(index) / Float32(FRAMES)
        var depth = Float32(1.5) + Float32(10.0) * (
            Float32(0.5) - Float32(0.5) * cos(turn)
        )
        frames.append(frame_at(renderer, camera, assets, scene, node, depth))

    write_example(frames, destination, DELAY_MS, FRAMES, frame_clock)
