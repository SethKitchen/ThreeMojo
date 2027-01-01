# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A camera that orbits a target, from three.js
`examples/jsm/controls/OrbitControls.js`.

The controls hold a target and turn input into three changes to the
camera: a rotation about the target, a dolly toward it or away, and a pan
that moves the target and the camera together. `handle` takes one input
event and adds its change to what is pending. `update` applies what is
pending, once a frame, and places the camera.

The arithmetic is three.js's. The camera's offset from the target is a
radius and two angles: `theta` about the y axis from +z, and `phi` down
from +y. A drag the height of the view turns the camera a whole turn. A
wheel notch scales the radius by 0.95. A pan moves the target by the
distance a drag covers at the target's depth, so the point under the
pointer stays under it.

The offset is turned into a frame whose y is the camera's up first, as
three.js turns it, so the poles are along the camera's up. A
`PerspectiveCamera` dollies; an `OrthographicCamera` zooms, between
`min_zoom` and `max_zoom`, and pans by the extent its volume covers. With
`zoom_to_cursor` a dolly or a zoom goes toward the point under the
pointer, as three.js's does.

With `screen_space_panning` off, a pan up the view moves the target
forward in the plane at right angles to the camera's up, as three.js's
does. `MapControls` in `controls.map_controls` pans that way.

A finger is a pointer of type `TOUCH_POINTER`. One finger does what
`touch_one` says, and two fingers do what `touch_two` says: three.js's
`touches.ONE` and `touches.TWO`. Two fingers act at the point midway
between them, and their distance apart is the dolly.

Differences from three.js: a mouse button and a finger do not count
together, and a two-finger move with one finger left does nothing.
three.js raises a `TypeError` in both cases. A dolly between two fingers
on one pixel is no dolly, where three.js divides by zero.
"""
from core.ordinal import ordinal_valid

from cameras.orthographic_camera import OrthographicCamera
from cameras.perspective_camera import PerspectiveCamera
from controls.input import (
    ARROW_DOWN,
    ARROW_LEFT,
    ARROW_RIGHT,
    ARROW_UP,
    KEY_DOWN,
    InputEvent,
    button_choice,
    require_named,
    require_input,
    pixel_center_ndc,
    Key,
    POINTER_CANCEL,
    POINTER_DOWN,
    POINTER_MOVE,
    POINTER_UP,
    PointerButton,
    WHEEL,
)
from math.matrix4 import Matrix4
from math.utils import clamp, scaled_side
from math.quaternion import Quaternion
from math.spherical import Spherical
from math.vector3 import Vector3
from std.math import inf, isfinite, pi, sqrt, tan
from units.measure import angle_radians
from units.si import Angle, Duration, Length, METER, RADIAN, SECOND

# A change smaller than this, squared, is no change. three.js: `_EPS`.
comptime EPSILON = Float32(1e-6)
# The browser's wheel moves by about a hundred pixels a notch, and three.js
# scales a dolly by 0.95 for each hundred.
comptime ZOOM_BASE = Float32(0.95)
comptime WHEEL_PIXELS = Float32(100)
# A camera that looks more than 20 degrees away from level keeps its target
# on the plane through it after a zoom to the cursor, when not panning in
# screen space. three.js: `_TILT_LIMIT`, the cosine of 70 degrees.
comptime TILT_LIMIT = Float32(0.3420201433256687)
# three.js turns an automatic rotation at `auto_rotate_speed` turns per
# minute, so the default of 2 is one turn in 30 seconds.
comptime SECONDS_PER_MINUTE = Float32(60)
comptime TAU = Float32(2 * pi)


@fieldwise_init
struct OrbitAction(Equatable, ImplicitlyCopyable, Writable):
    """What a pointer button does to the camera, as a type rather than a
    bare int. three.js: `MOUSE.ROTATE`, `MOUSE.DOLLY` and `MOUSE.PAN`."""

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the three actions, or none.

        Returns:
            Whether the value names an action.
        """
        return ordinal_valid(self.value, 3)


comptime NO_ACTION = OrbitAction(0)
comptime ROTATE = OrbitAction(1)
comptime DOLLY = OrbitAction(2)
comptime PAN = OrbitAction(3)


@fieldwise_init
struct TouchAction(Equatable, ImplicitlyCopyable, Writable):
    """What one finger or two fingers do to the camera, as a type rather
    than a bare int. three.js: `TOUCH.ROTATE`, `TOUCH.PAN`,
    `TOUCH.DOLLY_PAN` and `TOUCH.DOLLY_ROTATE`."""

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the four actions, or none.

        Returns:
            Whether the value names a touch action.
        """
        return ordinal_valid(self.value, 4)


comptime NO_TOUCH_ACTION = TouchAction(0)
# One finger rotates, or two fingers do with `TOUCH_DOLLY_ROTATE`.
comptime TOUCH_ROTATE = TouchAction(1)
comptime TOUCH_PAN = TouchAction(2)
# Two fingers dolly by their distance apart and pan by their midpoint.
comptime TOUCH_DOLLY_PAN = TouchAction(3)
# Two fingers dolly by their distance apart and rotate by their midpoint.
comptime TOUCH_DOLLY_ROTATE = TouchAction(4)


def require_dolly_factor(scale: Float32) raises:
    """Refuse a dolly factor outside zero to one.

    Nothing. The call returns when the factor is in that range.

    Args:
        scale: The factor, between zero and one.

    Raises:
        Error: If the factor is not between zero and one.
    """
    if not (scale > 0 and scale <= 1):
        raise Error("A dolly factor must be in (0, 1], got ", scale)


struct OrbitControls(Copyable, Movable):
    """Turns pointer, wheel and key input into a camera orbiting a target."""

    # The point the camera orbits and looks at.
    var target: Vector3
    # False to ignore all input but a release, which ends a drag, as in
    # three.js. `update` still applies what is pending.
    var enabled: Bool
    # How near the camera can dolly to the target, and how far from it.
    var min_distance: Length
    var max_distance: Length
    # How far down from straight above the camera can go, and how far.
    # Zero and a half turn are the poles.
    var min_polar_angle: Angle
    var max_polar_angle: Angle
    # The limits of the angle about y. Infinite, the default, is no limit.
    var min_azimuth_angle: Angle
    var max_azimuth_angle: Angle
    # True to let a change die away over frames instead of stopping.
    var enable_damping: Bool
    # How much of what is pending each frame applies, with damping.
    var damping_factor: Float32
    var enable_rotate: Bool
    var rotate_speed: Float32
    var enable_zoom: Bool
    var zoom_speed: Float32
    var enable_pan: Bool
    var pan_speed: Float32
    # How many pixels an arrow key pans by.
    var key_pan_speed: Float32
    # How fast Shift or Ctrl and an arrow turns the camera, three.js's
    # `keyRotateSpeed`: apart from `rotate_speed`, one by default.
    var key_rotate_speed: Float32
    # The keys that pan or turn, three.js's `keys`: the arrows by default.
    var key_left: Key
    var key_up: Key
    var key_right: Key
    var key_bottom: Key
    # The center of a sphere the target is kept in, three.js's `cursor`,
    # between `min_target_radius` and `max_target_radius` from it. Zero
    # and infinity by default: no limit.
    var cursor: Vector3
    var min_target_radius: Length
    var max_target_radius: Length
    # True to turn about the target by itself while no button is held.
    var auto_rotate: Bool
    # Turns per minute.
    var auto_rotate_speed: Float32
    # What each button does. three.js: `mouseButtons`.
    var primary_action: OrbitAction
    var middle_action: OrbitAction
    var secondary_action: OrbitAction
    # What one finger and two fingers do. three.js: `touches.ONE` and
    # `touches.TWO`. One finger can rotate or pan. Two fingers can dolly
    # and pan, or dolly and rotate. Any other action does nothing.
    var touch_one: TouchAction
    var touch_two: TouchAction
    # How far an orthographic camera can zoom out and in, three.js's
    # `minZoom` and `maxZoom`. Zero and infinity by default.
    var min_zoom: Float32
    var max_zoom: Float32
    # True to dolly toward the point under the pointer rather than toward
    # the target, three.js's `zoomToCursor`. False by default.
    var zoom_to_cursor: Bool
    # True to pan up the view; False to pan forward in the plane at right
    # angles to the camera's up. three.js's `screenSpacePanning`, True by
    # default.
    var screen_space_panning: Bool

    # The action of the button held, and where the pointer last was.
    var _action: OrbitAction
    var _last_x: Int
    var _last_y: Int
    # The action of the fingers down, three.js's touch states.
    var _touch_state: TouchAction
    # The fingers down, in the order they came, and where each one is:
    # three.js's `_pointers` and `_pointerPositions`.
    var _pointers: List[Int]
    var _pointer_xs: List[Float64]
    var _pointer_ys: List[Float64]
    # Where a touch rotation and a touch pan last were, and how far apart
    # the two fingers of a dolly last were: three.js's `_rotateStart`,
    # `_panStart` and `_dollyStart`.
    var _touch_rotate_x: Float64
    var _touch_rotate_y: Float64
    var _touch_pan_x: Float64
    var _touch_pan_y: Float64
    var _touch_dolly: Float64
    # What is pending: radians about y, radians down, a factor on the
    # radius and a move of the target.
    var _delta_theta: Float32
    var _delta_phi: Float32
    var _scale: Float32
    # Whether the last orbit changed the distance, three.js's `zoomChanged`.
    var _zoomed: Bool
    var _pan: Vector3
    # A zoom toward the cursor waiting for `update`: where the pointer was
    # in normalized device coordinates, and the ray through it.
    var _cursor: Bool
    var _cursor_x: Float32
    var _cursor_y: Float32
    var _dolly_direction: Vector3
    # The angles the last update left the camera at, three.js's
    # `_spherical`: down from the up axis, and about it.
    var _phi: Float32
    var _theta: Float32
    # What `save_state` saved, three.js's `target0`, `position0` and
    # `zoom0`. None before the first save.
    var _saved: Optional[List[Vector3]]
    var _saved_zoom: Float32
    # Where the camera and the target were when `update` last returned
    # True, three.js's `_lastPosition` and `_lastTargetPosition`. None
    # before the first update.
    var _last_position: Optional[Vector3]
    var _last_target: Vector3

    def __init__(out self, target: Vector3 = Vector3(0, 0, 0)):
        """Create controls about `target`, with three.js's defaults.

        Args:
            target: The point to orbit.
        """
        self.target = target
        self.enabled = True
        self.min_distance = Length(0.0, METER)
        self.max_distance = Length(inf[DType.float32](), METER)
        self.min_polar_angle = Angle(0.0, RADIAN)
        self.max_polar_angle = angle_radians(pi)
        self.min_azimuth_angle = Angle(-inf[DType.float32](), RADIAN)
        self.max_azimuth_angle = Angle(inf[DType.float32](), RADIAN)
        self.enable_damping = False
        self.damping_factor = 0.05
        self.enable_rotate = True
        self.rotate_speed = 1.0
        self.enable_zoom = True
        self.zoom_speed = 1.0
        self.enable_pan = True
        self.pan_speed = 1.0
        self.key_pan_speed = 7.0
        self.key_rotate_speed = 1.0
        self.key_left = ARROW_LEFT
        self.key_up = ARROW_UP
        self.key_right = ARROW_RIGHT
        self.key_bottom = ARROW_DOWN
        self.cursor = Vector3(0, 0, 0)
        self.min_target_radius = Length(0.0, METER)
        self.max_target_radius = Length(inf[DType.float32](), METER)
        self.auto_rotate = False
        self.auto_rotate_speed = 2.0
        self.primary_action = ROTATE
        self.middle_action = DOLLY
        self.secondary_action = PAN
        self.touch_one = TOUCH_ROTATE
        self.touch_two = TOUCH_DOLLY_PAN
        self._action = NO_ACTION
        self._last_x = 0
        self._last_y = 0
        self._touch_state = NO_TOUCH_ACTION
        self._pointers = List[Int]()
        self._pointer_xs = List[Float64]()
        self._pointer_ys = List[Float64]()
        self._touch_rotate_x = 0
        self._touch_rotate_y = 0
        self._touch_pan_x = 0
        self._touch_pan_y = 0
        self._touch_dolly = 0
        self._delta_theta = 0
        self._delta_phi = 0
        self._scale = 1
        self._zoomed = False
        self._pan = Vector3(0, 0, 0)
        self.min_zoom = 0
        self.max_zoom = inf[DType.float32]()
        self.zoom_to_cursor = False
        self.screen_space_panning = True
        self._cursor = False
        self._cursor_x = 0
        self._cursor_y = 0
        self._dolly_direction = Vector3(0, 0, 0)
        self._phi = 0
        self._theta = 0
        self._saved = None
        self._saved_zoom = 1
        self._last_position = None
        self._last_target = target

    # --- the three changes -------------------------------------------------

    def rotate_left(mut self, angle: Angle):
        """Turn the camera about the target's y axis, to the left.

        Args:
            angle: How far. Negative turns to the right.
        """
        self._delta_theta -= angle.to(RADIAN)

    def rotate_up(mut self, angle: Angle):
        """Turn the camera up over the target.

        Args:
            angle: How far. Negative turns down.
        """
        self._delta_phi -= angle.to(RADIAN)

    def dolly_in(mut self, scale: Float32) raises:
        """Move the camera toward the target.

        Args:
            scale: The factor on the distance, between zero and one.

        Raises:
            Error: If the factor is not between zero and one.
        """
        require_dolly_factor(scale)
        self._scale *= scale

    def dolly_out(mut self, scale: Float32) raises:
        """Move the camera away from the target.

        Args:
            scale: The factor the distance is divided by, between zero and
                one.

        Raises:
            Error: If the factor is not between zero and one.
        """
        require_dolly_factor(scale)
        self._scale /= scale

    def pan(
        mut self,
        delta_x: Float32,
        delta_y: Float32,
        camera: PerspectiveCamera,
        viewport_height: Int,
    ) raises:
        """Move the target and the camera across the view.

        A pan by the height of the view moves them by the height the view
        covers at the target's distance.

        Args:
            delta_x: Pixels to the right the view content moves.
            delta_y: Pixels down the view content moves.
            camera: The camera, for its direction and its field of view.
            viewport_height: The view's height, in pixels.

        Raises:
            Error: If the height is not positive, or the view's width does
                not fit in an integer.
        """
        self._pan_by(
            delta_x,
            delta_y,
            _perspective_view(camera, self.target, viewport_height),
        )

    def pan(
        mut self,
        delta_x: Float32,
        delta_y: Float32,
        camera: OrthographicCamera,
        viewport_width: Int,
        viewport_height: Int,
    ) raises:
        """Move the target and an orthographic camera across the view.

        A pan by the width of the view moves them by the width the view
        covers at its zoom, as three.js's `panLeft` and `panUp` measure an
        orthographic camera.

        Args:
            delta_x: Pixels to the right the view content moves.
            delta_y: Pixels down the view content moves.
            camera: The camera, for its direction, extents and zoom.
            viewport_width: The view's width, in pixels.
            viewport_height: The view's height, in pixels.

        Raises:
            Error: If a size is not positive.
        """
        self._pan_by(
            delta_x,
            delta_y,
            _orthographic_view(camera, viewport_width, viewport_height),
        )

    def _pan_by(mut self, delta_x: Float32, delta_y: Float32, view: _View):
        """Move the target by pixels, at a view's meters a pixel.

        Args:
            delta_x: Pixels to the right the view content moves.
            delta_y: Pixels down the view content moves.
            view: The camera, as the controls see it.
        """
        var upward = view.above
        if not self.screen_space_panning:
            # three.js: the camera's up crossed with its right, which is
            # forward along the plane at right angles to the up.
            upward = view.up
            upward.cross(view.right)
        # The content follows the pointer, so the camera moves the other
        # way across the view and the same way up it.
        self._pan = self._pan + view.right * (-delta_x * view.per_x)
        self._pan = self._pan + upward * (delta_y * view.per_y)

    # --- input -------------------------------------------------------------

    def handle(
        mut self,
        event: InputEvent,
        camera: PerspectiveCamera,
        viewport_height: Int,
    ) raises:
        """Add the change one input event asks for to what is pending.

        A button press starts its action and a release ends it. A move
        with an action going rotates, dollies or pans by how far the
        pointer went. Shift or Ctrl swaps a rotation for a pan and a pan
        for a rotation, as in three.js. A wheel notch dollies. An arrow
        pans by `key_pan_speed` pixels, or with Shift or Ctrl rotates. A
        resize changes nothing here. A release ends a drag also while
        `enabled` is False, as three.js's `onPointerUp` does.

        A finger down starts `touch_one`, and a second finger starts
        `touch_two`. A finger that lifts, or that the window cancels,
        leaves the action of the fingers still down.

        Args:
            event: The event, with its position in pixels.
            camera: The camera, which a pan moves across. The view is as
                wide as its aspect makes it.
            viewport_height: The view's height, in pixels.

        Raises:
            Error: If the event's kind, button, key or pointer is
                invalid, an action is invalid, the height is not
                positive, or the view's width does not fit in an integer.
        """
        self._handle(
            event, _perspective_view(camera, self.target, viewport_height)
        )

    def handle(
        mut self,
        event: InputEvent,
        camera: OrthographicCamera,
        viewport_width: Int,
        viewport_height: Int,
    ) raises:
        """Add the change one input event asks for, for an orthographic
        camera. A dolly changes its zoom rather than its distance.

        Args:
            event: The event, with its position in pixels.
            camera: The camera, which a pan moves across.
            viewport_width: The view's width, in pixels.
            viewport_height: The view's height, in pixels.

        Raises:
            Error: If the event's kind, button, key or pointer is
                invalid, an action is invalid, or a size is not positive.
        """
        self._handle(
            event,
            _orthographic_view(camera, viewport_width, viewport_height),
        )

    def _handle(mut self, event: InputEvent, view: _View) raises:
        """Add the change one input event asks for, for any camera.

        Args:
            event: The event, with its position in pixels.
            view: The camera, as the controls see it.

        Raises:
            Error: If the event's kind, button, key or pointer is
                invalid, or an action is invalid.
        """
        require_input(event)
        if event.kind == POINTER_UP or event.kind == POINTER_CANCEL:
            # three.js's `onPointerUp` does not read `enabled`, and it
            # hears `pointercancel` too. So a drag that the controls were
            # turned off during ends at its release.
            if event.is_touch():
                self._touch_up(event)
            else:
                self._action = NO_ACTION
            return
        if not self.enabled:
            return
        if event.kind == POINTER_DOWN:
            if event.is_touch():
                self._touch_down(event)
            else:
                self._press(event, view)
        elif event.kind == POINTER_MOVE:
            if event.is_touch():
                self._touch_move(event, view)
            else:
                self._move(event, view)
        elif event.kind == WHEEL:
            self._wheel(event, view)
        elif event.kind == KEY_DOWN:
            self._key(event, view)

    # --- touch ---------------------------------------------------------------

    def _finger(self, id: Int) -> Int:
        """Return where a finger is in the list of fingers down.

        Args:
            id: The finger's pointer id.

        Returns:
            Its index, or -1 for a finger the controls do not follow.
        """
        for index in range(len(self._pointers)):
            if self._pointers[index] == id:
                return index
        return -1

    def _other(self, id: Int) -> Int:
        """Return the index of the second finger of a pair. three.js:
        `_getSecondPointerPosition`.

        Args:
            id: The pointer id of the finger the event is about.

        Returns:
            The index of the second finger down when the event is about
            the first one, else the index of the first.
        """
        return 1 if self._pointers[0] == id else 0

    def _touch_point(self, id: Int, x: Float64, y: Float64) -> List[Float64]:
        """Return where a touch action is: at the one finger down, or
        midway between a finger and the other one.

        three.js reads the place the same way in `_handleTouchStartRotate`,
        `_handleTouchStartPan` and their moves.

        Args:
            id: The pointer id of the finger the event is about.
            x: That finger's x, in pixels.
            y: That finger's y, in pixels.

        Returns:
            The x and the y, in pixels.
        """
        if len(self._pointers) == 1:
            return [x, y]
        var other = self._other(id)
        return [
            0.5 * (x + self._pointer_xs[other]),
            0.5 * (y + self._pointer_ys[other]),
        ]

    def _touch_down(mut self, event: InputEvent) raises:
        """Follow a new finger and start the action of the fingers down.
        three.js: `onPointerDown` for a touch.

        Args:
            event: The finger's press.

        Raises:
            Error: If a touch action is invalid.
        """
        var id = event.pointer_id.value
        if self._finger(id) >= 0:
            return
        self._pointers.append(id)
        self._pointer_xs.append(Float64(event.x))
        self._pointer_ys.append(Float64(event.y))
        self._touch_start(id, Float64(event.x), Float64(event.y))

    def _touch_start(mut self, id: Int, x: Float64, y: Float64) raises:
        """Start the action of the fingers that are down now. three.js:
        `onTouchStart`.

        One finger whose action is turned off has no action. Two fingers
        whose actions are both turned off leave the state as it was. Both
        are as in three.js.

        Args:
            id: The pointer id of the finger the event is about.
            x: That finger's x, in pixels.
            y: That finger's y, in pixels.

        Raises:
            Error: If a touch action is invalid.
        """
        require_named(
            self.touch_one.is_valid(), "touch action", self.touch_one.value
        )
        require_named(
            self.touch_two.is_valid(), "touch action", self.touch_two.value
        )
        var count = len(self._pointers)
        if count == 1 and self.touch_one == TOUCH_ROTATE:
            if not self.enable_rotate:
                self._touch_state = NO_TOUCH_ACTION
                return
            self._touch_start_rotate(id, x, y)
            self._touch_state = TOUCH_ROTATE
        elif count == 1 and self.touch_one == TOUCH_PAN:
            if not self.enable_pan:
                self._touch_state = NO_TOUCH_ACTION
                return
            self._touch_start_pan(id, x, y)
            self._touch_state = TOUCH_PAN
        elif count == 2 and self.touch_two == TOUCH_DOLLY_PAN:
            if not self.enable_zoom and not self.enable_pan:
                return
            if self.enable_zoom:
                self._touch_start_dolly(id, x, y)
            if self.enable_pan:
                self._touch_start_pan(id, x, y)
            self._touch_state = TOUCH_DOLLY_PAN
        elif count == 2 and self.touch_two == TOUCH_DOLLY_ROTATE:
            if not self.enable_zoom and not self.enable_rotate:
                return
            if self.enable_zoom:
                self._touch_start_dolly(id, x, y)
            if self.enable_rotate:
                self._touch_start_rotate(id, x, y)
            self._touch_state = TOUCH_DOLLY_ROTATE
        else:
            self._touch_state = NO_TOUCH_ACTION

    def _touch_start_rotate(mut self, id: Int, x: Float64, y: Float64):
        """Remember where a touch rotation starts. three.js:
        `_handleTouchStartRotate`.

        Args:
            id: The pointer id of the finger the event is about.
            x: That finger's x, in pixels.
            y: That finger's y, in pixels.
        """
        var at = self._touch_point(id, x, y)
        self._touch_rotate_x = at[0]
        self._touch_rotate_y = at[1]

    def _touch_start_pan(mut self, id: Int, x: Float64, y: Float64):
        """Remember where a touch pan starts. three.js:
        `_handleTouchStartPan`.

        Args:
            id: The pointer id of the finger the event is about.
            x: That finger's x, in pixels.
            y: That finger's y, in pixels.
        """
        var at = self._touch_point(id, x, y)
        self._touch_pan_x = at[0]
        self._touch_pan_y = at[1]

    def _fingers_apart(self, id: Int, x: Float64, y: Float64) -> Float64:
        """Return how far a finger is from the other one of a pair.

        Args:
            id: The pointer id of the finger the event is about.
            x: That finger's x, in pixels.
            y: That finger's y, in pixels.

        Returns:
            The distance, in pixels.
        """
        var other = self._other(id)
        var dx = x - self._pointer_xs[other]
        var dy = y - self._pointer_ys[other]
        return sqrt(dx * dx + dy * dy)

    def _touch_start_dolly(mut self, id: Int, x: Float64, y: Float64):
        """Remember how far apart the two fingers of a dolly start.
        three.js: `_handleTouchStartDolly`.

        Args:
            id: The pointer id of the finger the event is about.
            x: That finger's x, in pixels.
            y: That finger's y, in pixels.
        """
        self._touch_dolly = self._fingers_apart(id, x, y)

    def _touch_move(mut self, event: InputEvent, view: _View):
        """Rotate, pan or dolly by how far a finger moved. three.js:
        `onTouchMove`.

        A two-finger action with one finger left does nothing. three.js
        raises a `TypeError` there.

        Args:
            event: The finger's move.
            view: The camera, as the controls see it.
        """
        var id = event.pointer_id.value
        var x = Float64(event.x)
        var y = Float64(event.y)
        var index = self._finger(id)
        if index >= 0:
            self._pointer_xs[index] = x
            self._pointer_ys[index] = y
        var state = self._touch_state
        if state == TOUCH_ROTATE:
            if self.enable_rotate:
                self._touch_move_rotate(id, x, y, view)
        elif state == TOUCH_PAN:
            if self.enable_pan:
                self._touch_move_pan(id, x, y, view)
        elif state == TOUCH_DOLLY_PAN:
            if len(self._pointers) < 2:
                return
            if self.enable_zoom:
                self._touch_move_dolly(id, x, y, view)
            if self.enable_pan:
                self._touch_move_pan(id, x, y, view)
        elif state == TOUCH_DOLLY_ROTATE:
            if len(self._pointers) < 2:
                return
            if self.enable_zoom:
                self._touch_move_dolly(id, x, y, view)
            if self.enable_rotate:
                self._touch_move_rotate(id, x, y, view)

    def _touch_move_rotate(
        mut self, id: Int, x: Float64, y: Float64, view: _View
    ):
        """Rotate by how far the touch point moved. three.js:
        `_handleTouchMoveRotate`.

        Args:
            id: The pointer id of the finger the event is about.
            x: That finger's x, in pixels.
            y: That finger's y, in pixels.
            view: The camera, as the controls see it.
        """
        var at = self._touch_point(id, x, y)
        var dx = Float32(at[0] - self._touch_rotate_x)
        var dy = Float32(at[1] - self._touch_rotate_y)
        var height = Float32(view.height)
        self.rotate_left(Angle(TAU * dx * self.rotate_speed / height, RADIAN))
        self.rotate_up(Angle(TAU * dy * self.rotate_speed / height, RADIAN))
        self._touch_rotate_x = at[0]
        self._touch_rotate_y = at[1]

    def _touch_move_pan(mut self, id: Int, x: Float64, y: Float64, view: _View):
        """Pan by how far the touch point moved. three.js:
        `_handleTouchMovePan`.

        Args:
            id: The pointer id of the finger the event is about.
            x: That finger's x, in pixels.
            y: That finger's y, in pixels.
            view: The camera, as the controls see it.
        """
        var at = self._touch_point(id, x, y)
        var dx = Float32(at[0] - self._touch_pan_x)
        var dy = Float32(at[1] - self._touch_pan_y)
        self._pan_by(dx * self.pan_speed, dy * self.pan_speed, view)
        self._touch_pan_x = at[0]
        self._touch_pan_y = at[1]

    def _touch_move_dolly(
        mut self, id: Int, x: Float64, y: Float64, view: _View
    ):
        """Dolly by how the distance between two fingers changed, toward
        the point midway between them with `zoom_to_cursor`. three.js:
        `_handleTouchMoveDolly`.

        Fingers that move apart bring the camera nearer. Two fingers on
        one pixel, before or after the move, are no dolly: three.js
        divides by zero there.

        Args:
            id: The pointer id of the finger the event is about.
            x: That finger's x, in pixels.
            y: That finger's y, in pixels.
            view: The camera, as the controls see it.
        """
        var distance = self._fingers_apart(id, x, y)
        var before = self._touch_dolly
        self._touch_dolly = distance
        if distance > 0 and before > 0:
            self._scale /= Float32(distance / before) ** self.zoom_speed
        var other = self._other(id)
        # The pixels are whole numbers, so the conversions are exact.
        var across = pixel_center_ndc(Int(x), view.width) + pixel_center_ndc(
            Int(self._pointer_xs[other]), view.width
        )
        var down = pixel_center_ndc(Int(y), view.height) + pixel_center_ndc(
            Int(self._pointer_ys[other]), view.height
        )
        self._aim_at(0.5 * across, -0.5 * down, view)

    def _touch_up(mut self, event: InputEvent) raises:
        """Stop following a finger, and start the action of the one finger
        left, if one is. three.js: `onPointerUp`.

        Args:
            event: The finger's release, or its cancel.

        Raises:
            Error: If a touch action is invalid.
        """
        var index = self._finger(event.pointer_id.value)
        if index >= 0:
            _ = self._pointers.pop(index)
            _ = self._pointer_xs.pop(index)
            _ = self._pointer_ys.pop(index)
        var count = len(self._pointers)
        if count == 0:
            self._touch_state = NO_TOUCH_ACTION
        elif count == 1:
            self._touch_start(
                self._pointers[0], self._pointer_xs[0], self._pointer_ys[0]
            )

    def _aim_at_cursor(mut self, event: InputEvent, view: _View):
        """Remember where the pointer is for a zoom toward it, three.js's
        `_updateZoomParameters`.

        Nothing is remembered unless `zoom_to_cursor` is set. The ray
        through the pointer is taken now, from where the camera is now, as
        three.js takes it.

        Args:
            event: A wheel notch or the press that starts a dolly.
            view: The camera, as the controls see it.
        """
        self._aim_at(
            pixel_center_ndc(event.x, view.width),
            -pixel_center_ndc(event.y, view.height),
            view,
        )

    def _aim_at(mut self, x: Float32, y: Float32, view: _View):
        """Remember a place in the view for a zoom toward it.

        Nothing is remembered unless `zoom_to_cursor` is set.

        Args:
            x: The place across the view, from minus one to one.
            y: The place up the view, from minus one to one.
            view: The camera, as the controls see it.
        """
        if not self.zoom_to_cursor:
            return
        self._cursor = True
        self._cursor_x = x
        self._cursor_y = y
        var through = view.inverse.transform_point(
            Vector3(self._cursor_x, self._cursor_y, 0.5)
        )
        var direction = through - view.eye
        direction.normalize()
        self._dolly_direction = direction

    def _press(mut self, event: InputEvent, view: _View) raises:
        """Start the action of the button pressed.

        Args:
            event: A pointer press.
            view: The camera, as the controls see it.

        Raises:
            Error: If the button's action is invalid.
        """
        var action = self.action_of(event.button)
        if event.shift or event.ctrl:
            if action == ROTATE:
                action = PAN
            elif action == PAN:
                action = ROTATE
        var allowed = False
        if action == ROTATE:
            allowed = self.enable_rotate
        elif action == DOLLY:
            allowed = self.enable_zoom
        elif action == PAN:
            allowed = self.enable_pan
        self._action = action if allowed else NO_ACTION
        self._last_x = event.x
        self._last_y = event.y
        if self._action == DOLLY:
            self._aim_at_cursor(event, view)

    def action_of(self, button: PointerButton) raises -> OrbitAction:
        """Return what a button does.

        Args:
            button: The button.

        Returns:
            Its action, or `NO_ACTION` for no button.

        Raises:
            Error: If the action set for the button is invalid.
        """
        var action = button_choice(
            button,
            self.primary_action,
            self.middle_action,
            self.secondary_action,
            NO_ACTION,
        )
        require_named(action.is_valid(), "orbit action", action.value)
        return action

    def _move(mut self, event: InputEvent, view: _View):
        """Rotate, dolly or pan by how far the pointer moved.

        Args:
            event: A pointer move.
            view: The camera, as the controls see it.
        """
        var dx = Float32(event.x - self._last_x)
        var dy = Float32(event.y - self._last_y)
        self._last_x = event.x
        self._last_y = event.y
        var height = Float32(view.height)
        if self._action == ROTATE:
            self.rotate_left(
                Angle(TAU * dx * self.rotate_speed / height, RADIAN)
            )
            self.rotate_up(Angle(TAU * dy * self.rotate_speed / height, RADIAN))
        elif self._action == DOLLY:
            # Down moves away, up moves nearer.
            if dy > 0:
                self._scale /= self._zoom_scale(dy)
            elif dy < 0:
                self._scale *= self._zoom_scale(dy)
            # Keep zooming toward where the drag started, after an update
            # has used the last aim up.
            self._aim_at(self._cursor_x, self._cursor_y, view)
        elif self._action == PAN:
            self._pan_by(dx * self.pan_speed, dy * self.pan_speed, view)

    def _zoom_scale(self, pixels: Float32) -> Float32:
        """Return the dolly factor for a drag or a wheel of `pixels`.

        Args:
            pixels: How far, either way.

        Returns:
            0.95 for each hundred pixels at the default speed.
        """
        return ZOOM_BASE ** (self.zoom_speed * abs(pixels) / WHEEL_PIXELS)

    def _wheel(mut self, event: InputEvent, view: _View):
        """Dolly by a wheel notch, unless a button's action or a touch
        action is going.

        A notch away from the user moves nearer, as in three.js.

        Args:
            event: A wheel notch.
            view: The camera, as the controls see it.
        """
        if (
            not self.enable_zoom
            or self._action != NO_ACTION
            or self._touch_state != NO_TOUCH_ACTION
        ):
            return
        self._aim_at_cursor(event, view)
        var factor = self._zoom_scale(Float32(event.wheel) * WHEEL_PIXELS)
        if event.wheel < 0:
            self._scale *= factor
        else:
            self._scale /= factor

    def _key(mut self, event: InputEvent, view: _View):
        """Pan by an arrow, or rotate by one with Shift or Ctrl.

        Args:
            event: A key.
            view: The camera, as the controls see it.
        """
        var x = Float32(0)
        var y = Float32(0)
        if event.key == self.key_up:
            y = 1
        elif event.key == self.key_bottom:
            y = -1
        elif event.key == self.key_left:
            x = 1
        elif event.key == self.key_right:
            x = -1
        else:
            return
        if event.shift or event.ctrl:
            if self.enable_rotate:
                # three.js's `keyRotateSpeed`, not the pointer's speed.
                var step = TAU * self.key_rotate_speed / Float32(view.height)
                self.rotate_left(Angle(x * step, RADIAN))
                self.rotate_up(Angle(y * step, RADIAN))
        elif self.enable_pan:
            self._pan_by(x * self.key_pan_speed, y * self.key_pan_speed, view)

    # --- the frame ---------------------------------------------------------

    def get_polar_angle(self) -> Angle:
        """Return how far down from the camera's up the last update left
        it, three.js's `getPolarAngle`.

        Returns:
            Zero straight above the target, half a turn straight below.
        """
        return Angle(self._phi, RADIAN)

    def get_azimuthal_angle(self) -> Angle:
        """Return how far about the up axis the last update left the
        camera, three.js's `getAzimuthalAngle`.

        Returns:
            The angle from the +z side, toward +x.
        """
        return Angle(self._theta, RADIAN)

    def get_distance(self, position: Vector3) -> Length:
        """Return how far a camera is from the target, three.js's
        `getDistance`. The camera is not held here, so it is asked.

        Args:
            position: The camera's position.

        Returns:
            The distance.
        """
        return Length((position - self.target).length(), METER)

    def _remember(mut self, position: Vector3, zoom: Float32):
        """Remember the target, `position` and `zoom` for `reset`."""
        var saved: List[Vector3] = [self.target, position]
        self._saved = saved^
        self._saved_zoom = zoom

    def _restore(mut self) raises -> Vector3:
        """Put the target back and return the saved camera position.

        Returns:
            The saved camera position.

        Raises:
            Error: If no state was saved.
        """
        if not self._saved:
            raise Error("OrbitControls: reset needs a state from save_state")
        var saved = self._saved.value().copy()
        self.target = saved[0]
        self._action = NO_ACTION
        self._touch_state = NO_TOUCH_ACTION
        # What damping has left to do would move the camera off again.
        self._delta_theta = 0
        self._delta_phi = 0
        self._scale = 1
        self._pan = Vector3(0, 0, 0)
        self._cursor = False
        return saved[1]

    def save_state(mut self, camera: PerspectiveCamera):
        """Remember the target, the camera's position and its zoom, three.js's
        `saveState`, for `reset`.

        Args:
            camera: The camera the controls place.
        """
        self._remember(camera.position, camera.zoom)

    def save_state(mut self, camera: OrthographicCamera):
        """Remember the target, the camera's position and its zoom.

        Args:
            camera: The camera the controls place.
        """
        self._remember(camera.position, camera.zoom)

    def reset(mut self, mut camera: PerspectiveCamera) raises:
        """Put the target and the camera back as `save_state` left them,
        three.js's `reset`, and let go of any button.

        Args:
            camera: The camera the controls place.

        Raises:
            Error: If no state was saved. three.js saves one as it is made,
                with the camera it is given; these controls are given none.
        """
        var position = self._restore()
        camera.zoom = self._saved_zoom
        camera.place(position, self.target)

    def reset(mut self, mut camera: OrthographicCamera) raises:
        """Put the target and the camera back as `save_state` left them.

        Args:
            camera: The camera the controls place.

        Raises:
            Error: If no state was saved.
        """
        var position = self._restore()
        camera.zoom = self._saved_zoom
        camera.place(position, self.target)

    def update(
        mut self, mut camera: PerspectiveCamera, delta: Duration
    ) -> Bool:
        """Apply what is pending and place the camera.

        Call it once a frame, after the frame's events. With damping, a
        part of each change applies and the rest waits for later frames.

        Args:
            camera: The camera to place. Its position is read, then set.
            delta: The time since the last frame, for an automatic rotation.

        Returns:
            True if the camera moved, turned or dollied since the last
            update that returned True, as three.js sends `change`.
        """
        var cursor = self.zoom_to_cursor and self._cursor
        var placed = self._orbit(camera.position, camera.up, delta, not cursor)
        if cursor:
            # three.js's zoom to the cursor: the camera moves down the ray
            # through the pointer by what the dolly takes off the distance,
            # and the target follows along the view direction.
            var reach = placed[0] - placed[1]
            var before = reach.length()
            var after = clamp(
                before * self._scale,
                self.min_distance.to(METER),
                self.max_distance.to(METER),
            )
            var forward = placed[1] - placed[0]
            forward.normalize()
            var position = placed[0] + self._dolly_direction * (before - after)
            self._zoomed = before != after
            placed = [
                position,
                self._cursor_target(
                    position, forward, after, placed[1], camera.up
                ),
            ]
            self._cursor = False
        self._scale = 1
        # A dolly smaller than the movement test still counts, as three.js
        # counts `zoomChanged`.
        var changed = self._settle(
            camera.position, placed[0], placed[1], self._zoomed
        )
        camera.place(placed[0], placed[1])
        return changed

    def update(
        mut self, mut camera: OrthographicCamera, delta: Duration
    ) raises -> Bool:
        """Apply what is pending to an orthographic camera and place it.

        A dolly changes the camera's zoom, kept between `min_zoom` and
        `max_zoom`, rather than its distance.

        Args:
            camera: The camera to place and zoom.
            delta: The time since the last frame, for an automatic rotation.

        Returns:
            True if the camera moved, turned or zoomed since the last
            update that returned True, as three.js sends `change`.

        Raises:
            Error: If the camera's zoom or volume is refused.
        """
        var cursor = self.zoom_to_cursor and self._cursor
        var was = camera.position
        var placed = self._orbit(camera.position, camera.up, delta, False)
        var old_zoom = camera.zoom
        var new_zoom = clamp(
            old_zoom / self._scale, self.min_zoom, self.max_zoom
        )
        self._scale = 1
        if cursor:
            # three.js: the point under the pointer before the zoom is kept
            # under it after, by moving the camera the difference.
            camera.place(placed[0], placed[1])
            var before = _unproject(camera, self._cursor_x, self._cursor_y)
            camera.zoom = new_zoom
            var after = _unproject(camera, self._cursor_x, self._cursor_y)
            var shift = before - after
            var forward = placed[1] - placed[0]
            var reach = forward.length()
            forward.normalize()
            var position = placed[0] + shift
            placed = [
                position,
                self._cursor_target(
                    position, forward, reach, placed[1], camera.up
                ),
            ]
            self._cursor = False
        camera.zoom = new_zoom
        var changed = self._settle(
            was, placed[0], placed[1], new_zoom != old_zoom
        )
        camera.place(placed[0], placed[1])
        return changed

    def _cursor_target(
        self,
        position: Vector3,
        forward: Vector3,
        reach: Float32,
        target: Vector3,
        up: Vector3,
    ) -> Vector3:
        """Return the target after a zoom to the cursor moved the camera.

        In screen space, it is straight ahead at the new distance. Else a
        camera that looks near level keeps its target, and one that looks
        up or down takes the point ahead on the plane at right angles to
        its up through the target, as three.js does.

        Args:
            position: Where the camera is now.
            forward: Where it looks, a unit direction.
            reach: The distance to the target after the zoom.
            target: The target before the zoom.
            up: The camera's up.

        Returns:
            The new target.
        """
        if self.screen_space_panning:
            return position + forward * reach
        var normal = up
        normal.normalize()
        var facing = normal.dot(forward)
        if abs(facing) < TILT_LIMIT:
            return target
        # three.js's `Ray.intersectPlane`: nothing behind the camera.
        var along = normal.dot(target - position) / facing
        if along < 0:
            return target
        return position + forward * along

    def _settle(
        mut self,
        was: Vector3,
        position: Vector3,
        target: Vector3,
        zoomed: Bool,
    ) -> Bool:
        """Keep a new target, and say whether anything changed since
        `update` last said so, as three.js's `update` says it.

        three.js compares with where the camera and the target were at the
        last change it reported, not at the last frame. So a change that
        dies away over many frames, each one too small to count, still
        counts once it adds up.

        Args:
            was: Where the camera was before this update.
            position: Where it goes.
            target: What it looks at.
            zoomed: Whether the distance or the zoom changed, three.js's
                `zoomChanged`.

        Returns:
            True if the camera zoomed, or the camera or the target moved.
        """
        if not self._last_position:
            # three.js's constructor runs `update` once, and keeps the
            # camera and the target it finds. These controls get no camera
            # until the first update.
            self._last_position = was
            self._last_target = self.target
        var moved = position - self._last_position.value()
        var shifted = target - self._last_target
        self.target = target
        var changed = (
            zoomed
            or moved.dot(moved) > EPSILON
            or shifted.dot(shifted) > EPSILON
        )
        if changed:
            self._last_position = position
            self._last_target = target
        return changed

    def _orbit(
        mut self,
        position: Vector3,
        up: Vector3,
        delta: Duration,
        scale_radius: Bool,
    ) -> List[Vector3]:
        """Apply the pending rotation and pan, and the dolly when asked.

        The offset from the target is turned into a frame whose y is the
        camera's up, as three.js's `quat` turns it, so that the polar
        angle is measured from the camera's up.

        Args:
            position: Where the camera is.
            up: The camera's up.
            delta: The time since the last frame.
            scale_radius: Whether the pending dolly scales the distance.
                The distance is kept within its limits either way.

        Returns:
            The new position, then the new target.
        """
        var upward = up
        upward.normalize()
        var to_y = Quaternion.from_unit_vectors(upward, Vector3(0, 1, 0))
        var back = to_y.conjugate()
        var spherical = Spherical.from_vector3(
            to_y.rotate(position - self.target)
        )
        var radius = spherical.radius
        var theta = spherical.theta.to(RADIAN)
        var phi = spherical.phi.to(RADIAN)

        if (
            self.auto_rotate
            and self._action == NO_ACTION
            and self._touch_state == NO_TOUCH_ACTION
        ):
            var turns = self.auto_rotate_speed * delta.to(SECOND)
            self.rotate_left(Angle(TAU * turns / SECONDS_PER_MINUTE, RADIAN))

        var share = self.damping_factor if self.enable_damping else Float32(1)
        theta += self._delta_theta * share
        phi += self._delta_phi * share
        theta = _limit_azimuth(
            theta,
            self.min_azimuth_angle.to(RADIAN),
            self.max_azimuth_angle.to(RADIAN),
        )
        phi = clamp(
            phi,
            self.min_polar_angle.to(RADIAN),
            self.max_polar_angle.to(RADIAN),
        )
        var factor = self._scale if scale_radius else Float32(1)
        var unscaled = radius
        radius = clamp(
            radius * factor,
            self.min_distance.to(METER),
            self.max_distance.to(METER),
        )
        self._zoomed = radius != unscaled
        var target = self.target + self._pan * share
        # three.js keeps the target within its radii of the cursor:
        # `target.sub( cursor ).clampLength( min, max ).add( cursor )`.
        var from_cursor = target - self.cursor
        var span = from_cursor.length()
        var kept = clamp(
            span,
            self.min_target_radius.to(METER),
            self.max_target_radius.to(METER),
        )
        target = self.cursor + from_cursor * (
            kept / (span if span != 0 else Float32(1))
        )

        var placed = Spherical(radius, Angle(phi, RADIAN), Angle(theta, RADIAN))
        placed.make_safe()
        self._phi = placed.phi.to(RADIAN)
        self._theta = placed.theta.to(RADIAN)
        var moved_to = target + back.rotate(placed.to_vector3())

        var keep = 1 - share
        self._delta_theta *= keep
        self._delta_phi *= keep
        self._pan = self._pan * keep
        return [moved_to, target]


def _per_pixel(span: Float32, pixels: Int) -> Float32:
    """Return how far one pixel of pan moves, `span / pixels`.

    The quotient is a `Float64`, as JavaScript's number is, and stored as
    `Float32`. A `Float32` pixel count drops a side past 2^24.

    Args:
        span: The distance the whole side covers.
        pixels: The side, in pixels.

    Returns:
        The distance one pixel covers.
    """
    return Float32(Float64(span) / Float64(pixels))


def _view_width(height: Int, aspect: Float32) raises -> Int:
    """Return `max(round(height * aspect), 1)`, as JavaScript rounds.

    The product is `math.utils.scaled_side`'s: `Float32` to 2^24, as
    JavaScript gets the whole width of an aspect such as 0.9, and `Float64`
    past it. The half is added in `Float64`: in `Float32` it rounds an odd
    height at or above 2^23 to the next even integer.

    Args:
        height: The view's height, in pixels.
        aspect: The width divided by the height.

    Returns:
        The width, at least one.

    Raises:
        Error: If the rounded width is not finite or does not fit in an
            integer.
    """
    var scaled = scaled_side(height, aspect) + 0.5
    # `Float64(Int.max)` is 2^63. `Int` of a float at or past it is not
    # the width. A float below `-2^63` is not one either.
    if (
        not isfinite(scaled)
        or scaled < -Float64(Int.max)
        or scaled >= Float64(Int.max)
    ):
        raise Error("A viewport width does not fit in an integer")
    return max(1, Int(scaled))


def _check_height(viewport_height: Int) raises:
    """Refuse a view with no height.

    Args:
        viewport_height: The view's height, in pixels.

    Raises:
        Error: If it is not positive.
    """
    if viewport_height <= 0:
        raise Error("A viewport height must be positive, got ", viewport_height)


@fieldwise_init
struct _View(ImplicitlyCopyable):
    """What the controls need of a camera to turn input into a change:
    its axes, which way is up, how many meters a pixel of pan moves,
    the view's size, and the matrix that takes a pixel back into space."""

    # The camera's right and its own y in the world: the first two rows of
    # its view matrix, three.js's columns of `object.matrix`. They hold the
    # nudge that `look_at` gives a camera that looks along its up.
    var right: Vector3
    var above: Vector3
    var up: Vector3
    # Meters a pixel of pan moves the target, across and up.
    var per_x: Float32
    var per_y: Float32
    var width: Int
    var height: Int
    var eye: Vector3
    # Normalized device space back to world space.
    var inverse: Matrix4


def _perspective_view(
    camera: PerspectiveCamera, target: Vector3, viewport_height: Int
) raises -> _View:
    """Return what the controls need of a perspective camera.

    A pixel pans by the height the view covers at the target's distance,
    over the view's height, across as well as up: three.js's `pan` for a
    perspective camera.

    Args:
        camera: The camera.
        target: The point it orbits.
        viewport_height: The view's height, in pixels.

    Returns:
        The view.

    Raises:
        Error: If the height is not positive, the view's width does not
            fit in an integer, or the camera's matrices are refused.
    """
    _check_height(viewport_height)
    var offset = camera.position - target
    var covered = offset.length() * tan(camera.fov.to(RADIAN) / 2)
    var per = _per_pixel(2 * covered, viewport_height)
    var width = _view_width(viewport_height, camera.aspect)
    var view = camera.view_matrix()
    var inverse = camera.projection_matrix()
    inverse.multiply(view)
    inverse.invert()
    return _View(
        _row(view, 0),
        _row(view, 1),
        camera.up,
        per,
        per,
        width,
        viewport_height,
        camera.position,
        inverse,
    )


def _orthographic_view(
    camera: OrthographicCamera,
    viewport_width: Int,
    viewport_height: Int,
) raises -> _View:
    """Return what the controls need of an orthographic camera.

    A pixel pans by the width or the height the volume covers at the
    camera's zoom, over the view's width or height: three.js's `pan` for
    an orthographic camera.

    Args:
        camera: The camera.
        viewport_width: The view's width, in pixels.
        viewport_height: The view's height, in pixels.

    Returns:
        The view.

    Raises:
        Error: If a size is not positive, or the camera's matrices are
            refused.
    """
    _check_height(viewport_height)
    if viewport_width <= 0:
        raise Error("A viewport width must be positive, got ", viewport_width)
    var wide = (camera.right.value - camera.left.value) / camera.zoom
    var tall = (camera.top.value - camera.bottom.value) / camera.zoom
    var view = camera.view_matrix()
    var inverse = camera.projection_matrix()
    inverse.multiply(view)
    inverse.invert()
    return _View(
        _row(view, 0),
        _row(view, 1),
        camera.up,
        _per_pixel(wide, viewport_width),
        _per_pixel(tall, viewport_height),
        viewport_width,
        viewport_height,
        camera.position,
        inverse,
    )


def _unproject(
    camera: OrthographicCamera, x: Float32, y: Float32
) raises -> Vector3:
    """Return the world point at a place on an orthographic camera's view,
    three.js's `Vector3.unproject` at depth zero.

    Args:
        camera: The camera, as placed and zoomed now.
        x: Across, in normalized device coordinates.
        y: Up, in normalized device coordinates.

    Returns:
        The point.

    Raises:
        Error: If the camera's matrices are refused.
    """
    var inverse = camera.projection_matrix()
    inverse.multiply(camera.view_matrix())
    inverse.invert()
    return inverse.transform_point(Vector3(x, y, 0))


def _row(view: Matrix4, row: Int) -> Vector3:
    """Return one of a camera's axes in the world, from its view matrix.

    Args:
        view: The camera's view matrix, a rotation and a move.
        row: 0 for the camera's right, 1 for its own y.

    Returns:
        The axis, unit length.
    """
    # Column-major, as three.js stores a matrix.
    ref e = view.elements
    return Vector3(e[row], e[4 + row], e[8 + row])


def _limit_azimuth(theta: Float32, low: Float32, high: Float32) -> Float32:
    """Keep an angle about y within its limits, as three.js does.

    Finite limits are brought into a half turn either side of zero first.
    When that puts the low limit above the high one, the allowed range
    passes through a half turn, and the angle goes to the nearer limit.

    Args:
        theta: The angle, in radians.
        low: The low limit, in radians, or minus infinity.
        high: The high limit, in radians, or infinity.

    Returns:
        The angle within the limits.
    """
    if not (isfinite(low) and isfinite(high)):
        return theta
    var lower = _wrap(low)
    var upper = _wrap(high)
    if lower <= upper:
        return clamp(theta, lower, upper)
    if theta > (lower + upper) / 2:
        return max(lower, theta)
    return min(upper, theta)


def _wrap(angle: Float32) -> Float32:
    """Bring a limit within a half turn of zero by one whole turn.

    Args:
        angle: The limit, in radians.

    Returns:
        The same direction, within a half turn of zero if it was within
        one and a half turns.
    """
    if angle < -Float32(pi):
        return angle + TAU
    if angle > Float32(pi):
        return angle - TAU
    return angle
