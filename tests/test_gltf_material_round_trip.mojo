# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for the newer material features `exporters.gltf` writes: the
occlusion texture and the second set of texture coordinates,
`KHR_texture_transform`, `KHR_materials_emissive_strength`, the
physical material extensions `loaders.gltf` reads with the maps of the
specular and clear coat ones, and the sheen, thin film and stretched lobe
with their maps.

Each test writes a scene, reads it back, writes what was read and reads
that again. The material must survive both trips.
"""

from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import NORMAL, POSITION, UV, UV1, BufferGeometry
from core.object3d import Object3D
from core.scene import Scene
from exporters.gltf import GLB, GltfPlacement, export_gltf
from loaders.gltf import load_gltf, split_glb
from loaders.json import JsonDocument, NO_NODE, parse_json
from materials.material import (
    BASIC,
    NO_TEXTURE,
    PHYSICAL,
    STANDARD,
    Material,
    physical_material,
    standard_material,
)
from math.vector2 import Vector2
from objects.mesh import Mesh
from render.framebuffer import Color, FloatColor
from render.srgb import LINEAR, SRGB, ColorSpace
from render.texture import (
    BILINEAR,
    CLAMP,
    COVERAGE,
    IGNORED,
    LINEAR_MIPMAP_LINEAR,
    LINEAR_MIPMAP_NEAREST,
    MIRROR,
    NEAREST,
    NEAREST_MIPMAP_LINEAR,
    NEAREST_MIPMAP_NEAREST,
    REPEAT,
    UV_CHANNEL_0,
    UV_CHANNEL_1,
    Filter,
    Texture,
)
from render.texture_store import TextureId
from std.math import inf
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Angle, Length, METER, NANOMETER, RADIAN

comptime TOLERANCE = Float64(1e-5)


def image(
    seed: Int, color_space: ColorSpace = SRGB, alpha_ignored: Bool = False
) raises -> Texture:
    """Return a three-by-two texture whose every texel is different."""
    var pixels = List[UInt8]()
    for texel in range(6):
        pixels.append(UInt8((seed + texel * 17) % 256))
        pixels.append(UInt8((seed * 3 + texel * 29) % 256))
        pixels.append(UInt8((seed * 7 + texel * 41) % 256))
        pixels.append(255)
    var built = Texture(3, 2, pixels^, color_space=color_space)
    if alpha_ignored:
        return built.ignoring_alpha()
    return built^


def data_image(seed: Int) raises -> Texture:
    """Return a texture of numbers: linear, its alpha ignored."""
    return image(seed, LINEAR, True)


def square(second_set: Bool) raises -> BufferGeometry:
    """Return a square with normals and one or two sets of coordinates."""
    var geometry = BufferGeometry()
    geometry.set_attribute(
        String(POSITION),
        BufferAttribute([Float32(-1), -1, 0, 1, -1, 0, 1, 1, 0, -1, 1, 0], 3),
    )
    geometry.set_attribute(
        String(NORMAL),
        BufferAttribute([Float32(0), 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1], 3),
    )
    geometry.set_attribute(
        String(UV), BufferAttribute([Float32(0), 0, 1, 0, 1, 1, 0, 1], 2)
    )
    if second_set:
        geometry.set_attribute(
            String(UV1),
            BufferAttribute([Float32(0.5), 0.5, 1, 0.5, 1, 1, 0.25, 0.75], 2),
        )
    geometry.set_index([0, 1, 2, 0, 2, 3])
    return geometry^


def one_mesh(
    mut assets: Assets, material: Material, second_set: Bool = False
) raises -> Scene:
    """Return a scene of one square on one node."""
    var scene = Scene()
    var node = scene.add(Object3D())
    var shape = assets.geometries.add(square(second_set))
    scene.add_mesh(Mesh(shape, assets.materials.add(material), node))
    return scene^


struct Trip(Movable):
    """A scene read back from a GLB, and the JSON it was read from."""

    var scene: Scene
    var assets: Assets
    var json: String

    def __init__(out self, scene: Scene, assets: Assets) raises:
        """Write a scene as a GLB and read it back."""
        var files = export_gltf(scene, assets, GLB)
        self.json = split_glb(files.document)[0]
        self.scene = Scene()
        self.assets = Assets()
        var parts = split_glb(files.document)
        _ = load_gltf(parts[0], parts[1], "", self.scene, self.assets)

    def material(self) raises -> Material:
        """Return the first mesh's material."""
        return self.assets.materials.get(self.scene.meshes[0].material)

    def again(self) raises -> Trip:
        """Write what was read and read it back once more."""
        return Trip(self.scene, self.assets)

    def document(self) raises -> JsonDocument:
        """Return the JSON that was written."""
        return parse_json(self.json)

    def first_material(self) raises -> Int:
        """Return the written document's first material node."""
        var document = self.document()
        return document.at(document.get(document.root(), "materials"), 0)


def extension_of(
    document: JsonDocument, owner: Int, name: String
) raises -> Int:
    """Return an object's extension, or `NO_NODE`."""
    var extensions = document.get(owner, "extensions")
    if extensions == NO_NODE:
        return NO_NODE
    return document.get(extensions, name)


def uses(document: JsonDocument, name: String) raises -> Bool:
    """Return True if `extensionsUsed` names an extension."""
    var used = document.get(document.root(), "extensionsUsed")
    if used == NO_NODE:
        return False
    for at in range(document.length(used)):
        if document.string(document.at(used, at)) == name:
            return True
    return False


# --- occlusion --------------------------------------------------------------


def check_occlusion(trip: Trip, original: Texture) raises:
    """Assert an ao map on the second set came back as it was written."""
    var material = trip.material()
    assert_true(material.ao_map != NO_TEXTURE)
    assert_almost_equal(material.ao_map_intensity, 0.5, atol=TOLERANCE)
    ref ao = trip.assets.textures.get(material.ao_map)
    assert_equal(ao.channel, UV_CHANNEL_1)
    assert_equal(ao.color_space, LINEAR)
    assert_equal(ao.alpha, IGNORED)
    assert_equal(ao.width, original.width)
    ref geometry = trip.assets.geometries.get(trip.scene.meshes[0].geometry)
    assert_true(geometry.has_attribute(String(UV1)))
    ref second = geometry.attribute_view(String(UV1)).data
    assert_equal(second[0], 0.5)
    assert_equal(second[7], 0.75)


def test_an_ao_map_on_the_second_set_survives_two_trips() raises:
    var assets = Assets()
    var baked = data_image(3)
    baked.channel = UV_CHANNEL_1
    var original = Texture(copy=baked)
    var ao = assets.textures.add(baked^)
    var scene = one_mesh(
        assets,
        standard_material(
            Color(200, 200, 200), ao_map=ao, ao_map_intensity=0.5
        ),
        second_set=True,
    )
    var first = Trip(scene, assets)
    var document = first.document()
    var occlusion = document.get(first.first_material(), "occlusionTexture")
    assert_equal(document.integer(document.get(occlusion, "texCoord")), 1)
    assert_equal(document.number(document.get(occlusion, "strength")), 0.5)
    var primitive = document.at(
        document.get(
            document.at(document.get(document.root(), "meshes"), 0),
            "primitives",
        ),
        0,
    )
    assert_true(
        document.has(document.get(primitive, "attributes"), "TEXCOORD_1")
    )
    check_occlusion(first, original)
    check_occlusion(first.again(), original)


def test_an_ao_map_on_the_first_set_writes_no_set_and_no_strength() raises:
    var assets = Assets()
    var ao = assets.textures.add(data_image(5))
    var scene = one_mesh(
        assets, standard_material(Color(200, 200, 200), ao_map=ao)
    )
    var trip = Trip(scene, assets)
    var document = trip.document()
    var occlusion = document.get(trip.first_material(), "occlusionTexture")
    assert_false(document.has(occlusion, "texCoord"))
    assert_false(document.has(occlusion, "strength"))
    var material = trip.material()
    assert_equal(material.ao_map_intensity, 1)
    assert_equal(
        trip.assets.textures.get(material.ao_map).channel, UV_CHANNEL_0
    )
    # A basic material's ao map is written, as three.js writes it, and read
    # as no occlusion, as three.js reads an unlit material.
    var flat = one_mesh(
        assets, Material(Color(200, 200, 200), kind=BASIC, ao_map=ao)
    )
    var unlit = Trip(flat, assets)
    assert_true(
        unlit.document().has(unlit.first_material(), "occlusionTexture")
    )
    assert_equal(unlit.material().ao_map, NO_TEXTURE)


# --- texture transforms -----------------------------------------------------


def check_same_sampling(got: Texture, expected: Texture) raises:
    """Assert a texture read back samples where the original samples.

    An original with `flip_y` is written upside down, so the texture read
    back holds its rows the other way up and reads them from the top, at
    the same coordinates. Any other original is written as it is and read
    back the same.
    """
    var flipped = expected.flip_y
    assert_false(got.flip_y)
    var mine = got.uv_transform()
    var theirs = expected.uv_transform()
    var corners: List[Float32] = [0, 0, 1, 0, 0.25, 0.75, 1, 1]
    for at in range(4):
        var point = Vector2(corners[at * 2], corners[at * 2 + 1])
        var want = theirs.transform_point(point)
        var have = mine.transform_point(point)
        assert_almost_equal(have.x, want.x, atol=TOLERANCE)
        assert_almost_equal(have.y, want.y, atol=TOLERANCE)
    var row = expected.width * 4
    for y in range(expected.height):
        var source = expected.height - 1 - y if flipped else y
        for x in range(row):
            assert_equal(
                got.pixels[y * row + x], expected.pixels[source * row + x]
            )


def test_a_moved_texture_is_written_with_a_transform() raises:
    var assets = Assets()
    var moved = image(1)
    moved.offset = Vector2(0.25, 0.5)
    moved.repeat = Vector2(2, 3)
    moved.rotation = Angle(0.5, RADIAN)
    moved.center = Vector2(0.5, 0.25)
    var original = Texture(copy=moved)
    var map = assets.textures.add(moved^)
    var scene = one_mesh(assets, standard_material(Color(9, 9, 9), map=map))
    var first = Trip(scene, assets)
    var document = first.document()
    assert_true(uses(document, "KHR_texture_transform"))
    var pbr = document.get(first.first_material(), "pbrMetallicRoughness")
    var transform = extension_of(
        document, document.get(pbr, "baseColorTexture"), "KHR_texture_transform"
    )
    assert_true(transform != NO_NODE)
    assert_equal(document.number(document.get(transform, "rotation")), 0.5)
    ref once = first.assets.textures.get(first.material().map)
    check_same_sampling(once, original)
    # Written again, the texture read back is written as it is, with the
    # same transform, and reads back to the same.
    var second = first.again()
    ref twice = second.assets.textures.get(second.material().map)
    var mine = twice.uv_transform()
    var theirs = once.uv_transform()
    for row in range(2):
        for column in range(3):
            assert_almost_equal(
                mine.get(row, column), theirs.get(row, column), atol=TOLERANCE
            )
    for index in range(len(once.pixels)):
        assert_equal(twice.pixels[index], once.pixels[index])


def test_maps_placed_apart_read_back_apart() raises:
    # Each map is written with its own transform and its own set, and read
    # back so, as three.js keeps a transform and a channel for each map.
    var assets = Assets()
    var moved = image(1)
    moved.offset = Vector2(0.25, 0.5)
    moved.repeat = Vector2(2, 3)
    var bumps = image(2, LINEAR, True)
    bumps.rotation = Angle(0.5, RADIAN)
    bumps.channel = UV_CHANNEL_1
    var glow = image(3)
    glow.repeat = Vector2(4, 1)
    var originals: List[Texture] = [
        Texture(copy=moved),
        Texture(copy=bumps),
        Texture(copy=glow),
    ]
    var scene = one_mesh(
        assets,
        standard_material(
            Color(9, 9, 9),
            map=assets.textures.add(moved^),
            normal_map=assets.textures.add(bumps^),
            emissive=Color(255, 255, 255),
            emissive_map=assets.textures.add(glow^),
        ),
        second_set=True,
    )
    var trip = Trip(scene, assets)
    var material = trip.material()
    var read: List[TextureId] = [
        material.map,
        material.normal_map,
        material.emissive_map,
    ]
    for index in range(3):
        ref got = trip.assets.textures.get(read[index])
        check_same_sampling(got, originals[index])
        assert_equal(got.channel, originals[index].channel)
    # Written again, each reads back to the same.
    var second = trip.again()
    ref twice = second.assets.textures.get(second.material().normal_map)
    assert_equal(twice.channel, UV_CHANNEL_1)
    check_same_sampling(twice, originals[1])


def transform_of(texture: Texture) raises -> Tuple[Bool, Bool, Bool, Bool]:
    """Write a texture as a base map and return which of `offset`,
    `rotation` and `scale` its transform names, and whether it has one."""
    var assets = Assets()
    var map = assets.textures.add(Texture(copy=texture))
    var scene = one_mesh(assets, standard_material(Color(9, 9, 9), map=map))
    var trip = Trip(scene, assets)
    var document = trip.document()
    var pbr = document.get(trip.first_material(), "pbrMetallicRoughness")
    var transform = extension_of(
        document, document.get(pbr, "baseColorTexture"), "KHR_texture_transform"
    )
    if transform == NO_NODE:
        return (False, False, False, False)
    ref back = trip.assets.textures.get(trip.material().map)
    check_same_sampling(back, texture)
    return (
        True,
        document.has(transform, "offset"),
        document.has(transform, "rotation"),
        document.has(transform, "scale"),
    )


def test_a_transform_names_only_what_moves() raises:
    var slid = image(2)
    slid.offset = Vector2(0.5, 0)
    var parts = transform_of(slid)
    assert_true(parts[0] and parts[1])
    assert_false(parts[2] or parts[3])
    var turned = image(2)
    turned.rotation = Angle(1.0, RADIAN)
    parts = transform_of(turned)
    assert_true(parts[2])
    assert_false(parts[1] or parts[3])
    var tiled = image(2)
    tiled.repeat = Vector2(1, 2)
    parts = transform_of(tiled)
    assert_true(parts[3])
    assert_false(parts[1] or parts[2])
    tiled.repeat = Vector2(2, 1)
    parts = transform_of(tiled)
    assert_true(parts[3])
    # A texture whose `v` already runs down is written as it is, with no
    # transform: `flip_y` is what says which way `v` reads the rows.
    var mirrored = image(2)
    mirrored.flip_y = False
    parts = transform_of(mirrored)
    assert_false(parts[0])
    mirrored.repeat = Vector2(1, -2)
    parts = transform_of(mirrored)
    assert_true(parts[3])


def test_the_placement_folds_the_flip_in() raises:
    var upright = image(4)
    var plain = GltfPlacement.of(upright)
    assert_false(plain.moves())
    # `flip_y` decides how the image is written, not the transform.
    var flipped = image(4)
    flipped.flip_y = False
    assert_true(GltfPlacement.of(flipped) == plain)
    flipped.channel = UV_CHANNEL_1
    assert_false(GltfPlacement.of(flipped) == plain)
    assert_equal(GltfPlacement.of(flipped).set, 1)
    var turned = image(4)
    turned.rotation = Angle(0.25, RADIAN)
    assert_true(GltfPlacement.of(turned).moves())
    assert_false(GltfPlacement.of(turned) == plain)
    var tiled = image(4)
    tiled.repeat = Vector2(1, 3)
    assert_true(GltfPlacement.of(tiled).moves())
    assert_false(GltfPlacement.of(tiled) == plain)
    var slid = image(4)
    slid.offset = Vector2(0.5, 0.5)
    assert_true(GltfPlacement.of(slid).moves())
    assert_false(GltfPlacement.of(slid) == plain)


def test_two_maps_combined_must_share_one_placement() raises:
    var assets = Assets()
    var rough = assets.textures.add(data_image(1))
    var shifted = data_image(2)
    shifted.offset = Vector2(0.5, 0)
    var metal = assets.textures.add(shifted^)
    var scene = one_mesh(
        assets,
        standard_material(
            Color(9, 9, 9), roughness_map=rough, metalness_map=metal
        ),
    )
    with assert_raises(contains="share one transform"):
        _ = export_gltf(scene, assets)
    # Moved together, they are combined and the reference carries the
    # transform once.
    var both = data_image(2)
    both.offset = Vector2(0.5, 0)
    var same = data_image(3)
    same.offset = Vector2(0.5, 0)
    var first = assets.textures.add(both^)
    var second = assets.textures.add(same^)
    var together = one_mesh(
        assets,
        standard_material(
            Color(9, 9, 9), roughness_map=first, metalness_map=second
        ),
    )
    var trip = Trip(together, assets)
    var material = trip.material()
    assert_true(material.roughness_map != NO_TEXTURE)
    assert_almost_equal(
        trip.assets.textures.get(material.roughness_map).offset.x,
        0.5,
        atol=TOLERANCE,
    )


# --- emissive strength ------------------------------------------------------


def test_an_emissive_intensity_is_written_as_a_strength() raises:
    var assets = Assets()
    var scene = one_mesh(
        assets,
        standard_material(
            Color(9, 9, 9), emissive=Color(255, 128, 0), emissive_intensity=4
        ),
    )
    var first = Trip(scene, assets)
    var document = first.document()
    assert_true(uses(document, "KHR_materials_emissive_strength"))
    var strength = extension_of(
        document, first.first_material(), "KHR_materials_emissive_strength"
    )
    assert_equal(document.number(document.get(strength, "emissiveStrength")), 4)
    for trip in [first.again(), first.again().again()]:
        var material = trip.material()
        assert_equal(material.emissive_intensity, 4)
        assert_equal(material.emissive.r, 255)
        assert_equal(material.emissive.g, 128)
        assert_equal(material.emissive.b, 0)
    # At one, nothing is written.
    var plain = one_mesh(
        assets, standard_material(Color(9, 9, 9), emissive=Color(10, 0, 0))
    )
    var trip = Trip(plain, assets)
    assert_false(uses(trip.document(), "KHR_materials_emissive_strength"))


# --- physical extensions ----------------------------------------------------


def check_glass(trip: Trip) raises:
    """Assert every physical field came back as `glass` sets it."""
    var material = trip.material()
    assert_equal(material.kind, PHYSICAL)
    assert_almost_equal(material.ior, 1.25, atol=TOLERANCE)
    assert_almost_equal(material.specular_intensity, 0.5, atol=TOLERANCE)
    assert_equal(material.specular_color.r, 255)
    assert_equal(material.specular_color.g, 128)
    assert_equal(material.specular_color.b, 0)
    assert_almost_equal(material.clearcoat, 0.75, atol=TOLERANCE)
    assert_almost_equal(material.clearcoat_roughness, 0.25, atol=TOLERANCE)
    assert_almost_equal(material.transmission, 0.5, atol=TOLERANCE)
    assert_true(material.transmission_map != NO_TEXTURE)
    assert_almost_equal(material.thickness.to(METER), 0.125, atol=TOLERANCE)
    assert_true(material.thickness_map != NO_TEXTURE)
    assert_almost_equal(
        material.attenuation_distance.to(METER), 2, atol=TOLERANCE
    )
    assert_equal(material.attenuation_color.r, 64)
    assert_equal(material.attenuation_color.g, 200)
    assert_equal(material.attenuation_color.b, 255)
    assert_almost_equal(material.dispersion, 3, atol=TOLERANCE)
    assert_almost_equal(material.diffuse_roughness, 0.625, atol=TOLERANCE)
    assert_true(material.diffuse_roughness_map != NO_TEXTURE)
    ref through = trip.assets.textures.get(material.transmission_map)
    assert_equal(through.color_space, LINEAR)
    assert_equal(through.alpha, IGNORED)


def test_every_physical_extension_survives_two_trips() raises:
    var assets = Assets()
    var through = assets.textures.add(data_image(6))
    var deep = assets.textures.add(data_image(7))
    var scene = one_mesh(
        assets,
        physical_material(
            Color(9, 9, 9),
            ior=1.25,
            specular_color=Color(255, 128, 0),
            specular_intensity=0.5,
            clearcoat=0.75,
            clearcoat_roughness=0.25,
            transmission=0.5,
            transmission_map=through,
            thickness=Length(0.125, METER),
            thickness_map=deep,
            attenuation_color=Color(64, 200, 255),
            attenuation_distance=Length(2.0, METER),
            dispersion=3,
            diffuse_roughness=0.625,
            diffuse_roughness_map=deep,
        ),
    )
    var first = Trip(scene, assets)
    var document = first.document()
    for name in [
        "KHR_materials_ior",
        "KHR_materials_specular",
        "KHR_materials_clearcoat",
        "KHR_materials_transmission",
        "KHR_materials_volume",
        "KHR_materials_dispersion",
        "KHR_materials_diffuse_roughness",
    ]:
        assert_true(uses(document, name), name)
    check_glass(first)
    check_glass(first.again())


def physical_names(material: Material) raises -> List[String]:
    """Write a material and return the extensions its JSON names."""
    var assets = Assets()
    var scene = one_mesh(assets, material)
    var trip = Trip(scene, assets)
    var document = trip.document()
    var names = List[String]()
    var extensions = document.get(trip.first_material(), "extensions")
    if extensions == NO_NODE:
        return names^
    for name in [
        "KHR_materials_ior",
        "KHR_materials_specular",
        "KHR_materials_clearcoat",
        "KHR_materials_transmission",
        "KHR_materials_volume",
        "KHR_materials_dispersion",
        "KHR_materials_sheen",
        "KHR_materials_iridescence",
        "KHR_materials_anisotropy",
        "KHR_materials_diffuse_roughness",
    ]:
        if document.has(extensions, name):
            names.append(name)
    return names^


def test_each_extension_is_written_only_when_it_says_something() raises:
    # A physical material at every default writes none, and reads back
    # as a standard one, as in three.js.
    var assets = Assets()
    var plain = one_mesh(assets, physical_material(Color(9, 9, 9)))
    var trip = Trip(plain, assets)
    assert_false(trip.document().has(trip.first_material(), "extensions"))
    assert_equal(trip.material().kind, STANDARD)
    # Each field alone writes its own extension.
    var only = physical_names(
        physical_material(Color(9, 9, 9), specular_color=Color(255, 0, 0))
    )
    assert_equal(len(only), 1)
    assert_equal(only[0], "KHR_materials_specular")
    only = physical_names(
        physical_material(Color(9, 9, 9), clearcoat_roughness=0.5)
    )
    assert_equal(only[0], "KHR_materials_clearcoat")
    only = physical_names(
        physical_material(Color(9, 9, 9), diffuse_roughness=0.5)
    )
    assert_equal(len(only), 1)
    assert_equal(only[0], "KHR_materials_diffuse_roughness")
    only = physical_names(physical_material(Color(9, 9, 9), transmission=0.5))
    assert_equal(len(only), 1)
    assert_equal(only[0], "KHR_materials_transmission")
    only = physical_names(
        physical_material(
            Color(9, 9, 9), attenuation_distance=Length(3.0, METER)
        )
    )
    assert_equal(len(only), 1)
    assert_equal(only[0], "KHR_materials_volume")
    only = physical_names(
        physical_material(Color(9, 9, 9), attenuation_color=Color(0, 0, 0))
    )
    assert_equal(only[0], "KHR_materials_volume")
    # A volume with no distance writes none, and reads back infinite.
    var assets_two = Assets()
    var deep = assets_two.textures.add(data_image(8))
    var through = assets_two.textures.add(data_image(9))
    var glass = one_mesh(
        assets_two,
        physical_material(
            Color(9, 9, 9), thickness_map=deep, transmission_map=through
        ),
    )
    var back = Trip(glass, assets_two)
    var document = back.document()
    var volume = extension_of(
        document, back.first_material(), "KHR_materials_volume"
    )
    assert_false(document.has(volume, "attenuationDistance"))
    assert_equal(
        back.material().attenuation_distance.to(METER), inf[DType.float32]()
    )
    assert_true(back.material().thickness_map != NO_TEXTURE)
    assert_equal(back.material().transmission, 0)
    assert_true(back.material().transmission_map != NO_TEXTURE)


def test_an_extension_is_listed_once_for_many_materials() raises:
    var assets = Assets()
    var scene = Scene()
    var node = scene.add(Object3D())
    var shape = assets.geometries.add(square(False))
    for ior in [Float32(1.25), Float32(1.75)]:
        scene.add_mesh(
            Mesh(
                shape,
                assets.materials.add(
                    physical_material(Color(9, 9, 9), ior=ior)
                ),
                node,
            )
        )
    var trip = Trip(scene, assets)
    var document = trip.document()
    var used = document.get(document.root(), "extensionsUsed")
    assert_equal(document.length(used), 1)
    assert_almost_equal(
        trip.assets.materials.get(trip.scene.meshes[1].material).ior,
        1.75,
        atol=TOLERANCE,
    )


# --- sheen, thin film and stretched lobe ------------------------------------


def alpha_image(seed: Int) raises -> Texture:
    """Return a linear texture whose alpha holds a number per texel."""
    var pixels = List[UInt8]()
    for texel in range(6):
        pixels.append(UInt8((seed + texel * 17) % 256))
        pixels.append(UInt8((seed * 3 + texel * 29) % 256))
        pixels.append(UInt8((seed * 7 + texel * 41) % 256))
        pixels.append(UInt8((seed * 11 + texel * 37) % 256))
    return Texture(3, 2, pixels^, color_space=LINEAR)


def same_pixels(trip: Trip, id: TextureId, expected: Texture) raises:
    """Assert a texture read back holds the same bytes as another."""
    ref got = trip.assets.textures.get(id)
    assert_equal(len(got.pixels), len(expected.pixels))
    for index in range(len(expected.pixels)):
        assert_equal(got.pixels[index], expected.pixels[index])


def check_layers(trip: Trip) raises:
    """Assert every layer field came back as `layered` sets it."""
    var material = trip.material()
    assert_equal(material.kind, PHYSICAL)
    assert_equal(material.sheen, 1)
    assert_equal(material.sheen_color.r, 255)
    assert_equal(material.sheen_color.g, 64)
    assert_equal(material.sheen_color.b, 128)
    assert_almost_equal(material.sheen_roughness, 0.25, atol=TOLERANCE)
    assert_almost_equal(material.iridescence, 0.5, atol=TOLERANCE)
    assert_almost_equal(material.iridescence_ior, 1.75, atol=TOLERANCE)
    assert_almost_equal(
        material.iridescence_thickness_minimum.to(NANOMETER),
        150,
        atol=1e-3,
    )
    assert_almost_equal(
        material.iridescence_thickness_maximum.to(NANOMETER),
        600,
        atol=1e-3,
    )
    assert_almost_equal(material.anisotropy, 0.75, atol=TOLERANCE)
    assert_almost_equal(
        material.anisotropy_rotation.to(RADIAN), 0.5, atol=TOLERANCE
    )
    for id in [
        material.sheen_color_map,
        material.sheen_roughness_map,
        material.iridescence_map,
        material.iridescence_thickness_map,
        material.anisotropy_map,
    ]:
        assert_true(id != NO_TEXTURE)
    ref cloth = trip.assets.textures.get(material.sheen_roughness_map)
    assert_equal(cloth.color_space, LINEAR)
    assert_equal(cloth.alpha, COVERAGE)
    ref tint = trip.assets.textures.get(material.sheen_color_map)
    assert_equal(tint.color_space, SRGB)
    assert_equal(tint.alpha, IGNORED)
    ref film = trip.assets.textures.get(material.iridescence_map)
    assert_equal(film.color_space, LINEAR)
    assert_equal(film.alpha, IGNORED)


def test_a_sheen_a_film_and_a_stretch_survive_two_trips() raises:
    var assets = Assets()
    var rough = alpha_image(5)
    var original_rough = Texture(copy=rough)
    var scene = one_mesh(
        assets,
        physical_material(
            Color(9, 9, 9),
            sheen=1,
            sheen_color=Color(255, 64, 128),
            sheen_color_map=assets.textures.add(image(4)),
            sheen_roughness=0.25,
            sheen_roughness_map=assets.textures.add(rough^),
            iridescence=0.5,
            iridescence_ior=1.75,
            iridescence_thickness_minimum=Length(150.0, NANOMETER),
            iridescence_thickness_maximum=Length(600.0, NANOMETER),
            iridescence_map=assets.textures.add(data_image(6)),
            iridescence_thickness_map=assets.textures.add(data_image(7)),
            anisotropy=0.75,
            anisotropy_rotation=Angle(0.5, RADIAN),
            anisotropy_map=assets.textures.add(data_image(8)),
        ),
    )
    var first = Trip(scene, assets)
    var document = first.document()
    for name in [
        "KHR_materials_sheen",
        "KHR_materials_iridescence",
        "KHR_materials_anisotropy",
    ]:
        assert_true(uses(document, name), name)
    var stretch = extension_of(
        document, first.first_material(), "KHR_materials_anisotropy"
    )
    assert_equal(
        document.number(document.get(stretch, "anisotropyStrength")), 0.75
    )
    assert_true(document.has(stretch, "anisotropyTexture"))
    var film = extension_of(
        document, first.first_material(), "KHR_materials_iridescence"
    )
    assert_equal(
        document.number(document.get(film, "iridescenceThicknessMaximum")),
        600,
    )
    check_layers(first)
    # The roughness in the alpha comes back, upside down as written.
    check_same_sampling(
        first.assets.textures.get(first.material().sheen_roughness_map),
        original_rough,
    )
    var second = first.again()
    check_layers(second)
    same_pixels(
        second,
        second.material().sheen_roughness_map,
        first.assets.textures.get(first.material().sheen_roughness_map),
    )
    same_pixels(
        second,
        second.material().anisotropy_map,
        first.assets.textures.get(first.material().anisotropy_map),
    )


def test_a_moved_layer_map_keeps_its_transform() raises:
    var assets = Assets()
    var moved = data_image(3)
    moved.offset = Vector2(0.25, 0)
    var original = Texture(copy=moved)
    var scene = one_mesh(
        assets,
        physical_material(
            Color(9, 9, 9),
            anisotropy=0.5,
            anisotropy_map=assets.textures.add(moved^),
        ),
    )
    var first = Trip(scene, assets)
    var document = first.document()
    var stretch = extension_of(
        document, first.first_material(), "KHR_materials_anisotropy"
    )
    assert_true(
        extension_of(
            document,
            document.get(stretch, "anisotropyTexture"),
            "KHR_texture_transform",
        )
        != NO_NODE
    )
    check_same_sampling(
        first.assets.textures.get(first.material().anisotropy_map), original
    )
    var second = first.again()
    assert_almost_equal(
        second.assets.textures.get(second.material().anisotropy_map)
        .uv_transform()
        .get(0, 2),
        first.assets.textures.get(first.material().anisotropy_map)
        .uv_transform()
        .get(0, 2),
        atol=TOLERANCE,
    )


def test_a_sheen_amount_is_folded_into_its_color() raises:
    var assets = Assets()
    var scene = one_mesh(
        assets,
        physical_material(
            Color(9, 9, 9), sheen=0.5, sheen_color=Color(255, 255, 255)
        ),
    )
    var first = Trip(scene, assets)
    var document = first.document()
    var cloth = extension_of(
        document, first.first_material(), "KHR_materials_sheen"
    )
    var factor = document.get(cloth, "sheenColorFactor")
    assert_equal(document.number(document.at(factor, 0)), 0.5)
    # No maps: none is named.
    assert_false(document.has(cloth, "sheenColorTexture"))
    assert_false(document.has(cloth, "sheenRoughnessTexture"))
    var expected = FloatColor(0.5, 0.5, 0.5, 1).encode()
    for trip in [first.again(), first.again().again()]:
        var material = trip.material()
        assert_equal(material.sheen, 1)
        assert_equal(material.sheen_color.r, expected.r)
        assert_equal(material.sheen_color.b, expected.b)
        assert_equal(material.sheen_roughness, 1)
        assert_equal(material.sheen_color_map, NO_TEXTURE)


def test_a_layer_is_written_only_when_its_amount_is_not_zero() raises:
    # Each amount alone writes its own extension, and nothing else.
    var only = physical_names(physical_material(Color(9, 9, 9), sheen=0.25))
    assert_equal(len(only), 1)
    assert_equal(only[0], "KHR_materials_sheen")
    only = physical_names(physical_material(Color(9, 9, 9), iridescence=0.25))
    assert_equal(len(only), 1)
    assert_equal(only[0], "KHR_materials_iridescence")
    only = physical_names(physical_material(Color(9, 9, 9), anisotropy=0.25))
    assert_equal(len(only), 1)
    assert_equal(only[0], "KHR_materials_anisotropy")
    # A layer of zero draws nothing, and is not written, as in three.js.
    only = physical_names(
        physical_material(
            Color(9, 9, 9),
            sheen_color=Color(255, 0, 0),
            sheen_roughness=0.5,
            iridescence_ior=1.75,
            iridescence_thickness_maximum=Length(500.0, NANOMETER),
            anisotropy_rotation=Angle(1.0, RADIAN),
        )
    )
    assert_equal(len(only), 0)


def test_a_sampler_keeps_both_wraps_and_both_filters() raises:
    # three.js's `processSampler` writes `wrapS`, `wrapT`, `magFilter` and
    # `minFilter`, and `GLTFLoader` reads the four back.
    var filters: List[Filter] = [
        NEAREST_MIPMAP_NEAREST,
        LINEAR_MIPMAP_NEAREST,
        NEAREST_MIPMAP_LINEAR,
        LINEAR_MIPMAP_LINEAR,
    ]
    for index in range(len(filters)):
        var assets = Assets()
        var original = image(index + 1)
        original.wrap_s = REPEAT
        original.wrap_t = MIRROR
        original.mag_filter = NEAREST
        original.min_filter = filters[index]
        var map = assets.textures.add(Texture(copy=original))
        var trip = Trip(
            one_mesh(assets, standard_material(Color(9, 9, 9), map=map)),
            assets,
        )
        ref back = trip.assets.textures.get(trip.material().map)
        assert_equal(back.wrap_s, REPEAT)
        assert_equal(back.wrap_t, MIRROR)
        assert_equal(back.mag_filter, NEAREST)
        assert_equal(back.min_filter, filters[index])
        assert_true(back.levels > 1)
    # A mipmap filter with no chain to read is written as the filter it
    # reads inside a level.
    var assets = Assets()
    var flat = Texture(3, 2, List[UInt8](length=24, fill=120), mipmapped=False)
    flat.min_filter = LINEAR_MIPMAP_LINEAR
    flat.set_wrap(CLAMP)
    var map = assets.textures.add(Texture(copy=flat))
    var trip = Trip(
        one_mesh(assets, standard_material(Color(9, 9, 9), map=map)), assets
    )
    ref back = trip.assets.textures.get(trip.material().map)
    assert_equal(back.min_filter, BILINEAR)
    assert_equal(back.levels, 1)
    assert_equal(back.wrap_t, CLAMP)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()


# --- specular and clearcoat maps --------------------------------------------


def check_coat_maps(trip: Trip) raises:
    """Assert every specular and clearcoat field came back as
    `test_the_specular_and_clearcoat_maps_survive_two_trips` sets it."""
    var material = trip.material()
    assert_equal(material.kind, PHYSICAL)
    assert_almost_equal(material.specular_intensity, 0.5, atol=TOLERANCE)
    assert_almost_equal(material.clearcoat, 0.75, atol=TOLERANCE)
    assert_almost_equal(material.clearcoat_roughness, 0.25, atol=TOLERANCE)
    # Written from x and read with y flipped, as three.js does both.
    assert_equal(material.clearcoat_normal_scale.x, Float32(0.5))
    assert_equal(material.clearcoat_normal_scale.y, Float32(-0.5))
    for id in [
        material.specular_intensity_map,
        material.specular_color_map,
        material.clearcoat_map,
        material.clearcoat_roughness_map,
        material.clearcoat_normal_map,
    ]:
        assert_true(id != NO_TEXTURE)
    ref strength = trip.assets.textures.get(material.specular_intensity_map)
    assert_equal(strength.color_space, LINEAR)
    assert_equal(strength.alpha, COVERAGE)
    ref tint = trip.assets.textures.get(material.specular_color_map)
    assert_equal(tint.color_space, SRGB)
    assert_equal(tint.alpha, IGNORED)
    for id in [
        material.clearcoat_map,
        material.clearcoat_roughness_map,
        material.clearcoat_normal_map,
    ]:
        ref data = trip.assets.textures.get(id)
        assert_equal(data.color_space, LINEAR)
        assert_equal(data.alpha, IGNORED)


def test_the_specular_and_clearcoat_maps_survive_two_trips() raises:
    var assets = Assets()
    var strength = alpha_image(9)
    var original_strength = Texture(copy=strength)
    var scene = one_mesh(
        assets,
        physical_material(
            Color(9, 9, 9),
            specular_intensity=0.5,
            clearcoat=0.75,
            clearcoat_roughness=0.25,
            specular_intensity_map=assets.textures.add(strength^),
            specular_color_map=assets.textures.add(image(10, SRGB, True)),
            clearcoat_map=assets.textures.add(data_image(11)),
            clearcoat_roughness_map=assets.textures.add(data_image(12)),
            clearcoat_normal_map=assets.textures.add(data_image(13)),
            clearcoat_normal_scale=Vector2(0.5, 0.5),
        ),
    )
    var first = Trip(scene, assets)
    var document = first.document()
    var specular = extension_of(
        document, first.first_material(), "KHR_materials_specular"
    )
    assert_true(document.has(specular, "specularTexture"))
    assert_true(document.has(specular, "specularColorTexture"))
    var coat = extension_of(
        document, first.first_material(), "KHR_materials_clearcoat"
    )
    assert_true(document.has(coat, "clearcoatTexture"))
    assert_true(document.has(coat, "clearcoatRoughnessTexture"))
    var normals = document.get(coat, "clearcoatNormalTexture")
    assert_equal(document.number(document.get(normals, "scale")), 0.5)
    check_coat_maps(first)
    # The intensity in the alpha comes back, upside down as written.
    check_same_sampling(
        first.assets.textures.get(first.material().specular_intensity_map),
        original_strength,
    )
    var second = first.again()
    check_coat_maps(second)
    same_pixels(
        second,
        second.material().specular_intensity_map,
        first.assets.textures.get(first.material().specular_intensity_map),
    )
    same_pixels(
        second,
        second.material().clearcoat_normal_map,
        first.assets.textures.get(first.material().clearcoat_normal_map),
    )


def test_a_normal_scale_keeps_its_value_through_two_trips() raises:
    # The writer writes the scale's x, as three.js's `GLTFExporter` does,
    # and the reader flips y, as three.js's `assignFinalMaterial` does for
    # a geometry with no tangents. A scale read, written and read again
    # comes back the same.
    var assets = Assets()
    var scene = one_mesh(
        assets,
        standard_material(
            Color(9, 9, 9),
            normal_map=assets.textures.add(data_image(4)),
            normal_scale=Vector2(0.5, 0.5),
        ),
    )
    var first = Trip(scene, assets)
    var document = first.document()
    var normals = document.get(first.first_material(), "normalTexture")
    assert_equal(document.number(document.get(normals, "scale")), 0.5)
    assert_equal(first.material().normal_scale.x, Float32(0.5))
    assert_equal(first.material().normal_scale.y, Float32(-0.5))
    var second = first.again()
    var again = second.document()
    var written = again.get(second.first_material(), "normalTexture")
    assert_equal(again.number(again.get(written, "scale")), 0.5)
    assert_equal(second.material().normal_scale.x, Float32(0.5))
    assert_equal(second.material().normal_scale.y, Float32(-0.5))


def test_a_clearcoat_normal_map_at_a_scale_of_one_writes_none() raises:
    var assets = Assets()
    var scene = one_mesh(
        assets,
        physical_material(
            Color(9, 9, 9),
            clearcoat=1,
            clearcoat_normal_map=assets.textures.add(data_image(3)),
        ),
    )
    var first = Trip(scene, assets)
    var document = first.document()
    var coat = extension_of(
        document, first.first_material(), "KHR_materials_clearcoat"
    )
    var normals = document.get(coat, "clearcoatNormalTexture")
    assert_false(document.has(normals, "scale"))
    assert_false(document.has(coat, "clearcoatTexture"))
    var material = first.again().material()
    assert_equal(material.clearcoat_normal_scale.x, Float32(1))
    assert_equal(material.clearcoat_map, NO_TEXTURE)


def test_a_specular_map_alone_writes_the_specular_extension() raises:
    for which in range(2):
        var assets = Assets()
        var strength = NO_TEXTURE
        var tint = NO_TEXTURE
        if which == 0:
            strength = assets.textures.add(alpha_image(2))
        else:
            tint = assets.textures.add(image(2, SRGB, True))
        var scene = one_mesh(
            assets,
            physical_material(
                Color(9, 9, 9),
                specular_intensity_map=strength,
                specular_color_map=tint,
            ),
        )
        var trip = Trip(scene, assets)
        var document = trip.document()
        var specular = extension_of(
            document, trip.first_material(), "KHR_materials_specular"
        )
        assert_true(specular != NO_NODE)
        assert_equal(document.has(specular, "specularTexture"), which == 0)
        assert_equal(document.has(specular, "specularColorTexture"), which == 1)
        var material = trip.again().material()
        assert_equal(material.specular_intensity_map != NO_TEXTURE, which == 0)
        assert_equal(material.specular_color_map != NO_TEXTURE, which == 1)
