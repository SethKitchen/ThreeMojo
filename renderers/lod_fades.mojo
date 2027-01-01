# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The crossfade state each draw's node program reads.

three.js updates its `lodTransition` uniform before each object it draws.
A program here is shared by every draw of a material, so a draw in a
crossfade is given a program of its own: a copy with the state of its level
written in. The copies go after the scene's own programs for the length of
a frame. A scene with no crossfade, or with no program that reads the
state, has none.

A frame with builtin contexts, three.js's `renderer.contextNode`, gives each
mesh a copy too: the program with the contexts joined to it, after the
crossfade's copies. See `materials.context_nodes`.

See `materials.lod_nodes` for the nodes and `objects.lod` for the state.
"""

from core.assets import Assets
from core.object3d import NO_PARENT, NodeId
from core.scene import Scene
from materials.context_nodes import with_context
from materials.lod_nodes import LOD_TRANSITION_UNIFORM
from materials.node_program import NodeProgram, NodeProgramStore
from materials.node_program_id import NodeProgramId


struct LodFades(Movable):
    """Which programs read the crossfade state, and which LODs of a scene
    are in a crossfade."""

    # How many programs the scene has of its own; the copies come after.
    var base: Int
    # The programs that read the state, by id.
    var readers: List[Int]
    # The LODs in a crossfade, by their place in `Scene.lods`.
    var fading: List[Int]
    # The frame's contexts, the one that goes first at the front.
    var contexts: List[NodeProgramId]

    def __init__(out self):
        """Name no program and no LOD: every draw runs its own program."""
        self.base = 0
        self.readers = List[Int]()
        self.fading = List[Int]()
        self.contexts = List[NodeProgramId]()

    def __init__(
        out self,
        scene: Scene,
        assets: Assets,
        var contexts: List[NodeProgramId] = List[NodeProgramId](),
    ):
        """Find the LODs in a crossfade and the programs that show it.

        Args:
            scene: The scene, its LODs updated.
            assets: Where the programs are.
            contexts: The frame's contexts, from `Renderer.contexts`.
        """
        self.contexts = contexts^
        self.base = assets.programs.count()
        self.readers = List[Int]()
        self.fading = List[Int]()
        for index in range(len(scene.lods)):
            if scene.lods[index].transition_progress() != 0:
                self.fading.append(index)
        if len(self.fading) == 0:
            return
        for index in range(self.base):
            for name in assets.programs.programs[index].uniform_names:
                if name == LOD_TRANSITION_UNIFORM:
                    self.readers.append(index)

    def _level(self, scene: Scene, node: NodeId) raises -> Int:
        """Return which copy a node's level reads: twice the place of its
        LOD in `fading`, and one more for the level that fades out. -1 for
        a node of no LOD in a crossfade.

        The LOD is the nearest one above the node, as three.js looks for
        it, whether or not that one is in a crossfade.
        """
        var level = node
        while True:
            var above = scene.get(level).parent
            if above == NO_PARENT:
                return -1
            # `program` asks only when a program reads a crossfade, so there is
            # an LOD, and one in a crossfade.
            for index in range(len(scene.lods)):  # pragma: no branch
                ref lod = scene.lods[index]
                if lod.node != above:
                    continue
                for slot in range(len(self.fading)):  # pragma: no branch
                    if self.fading[slot] == index:
                        var shown = lod.levels[lod.current_level()].object
                        return slot * 2 + (1 if shown == level else 0)
                return -1
            level = above

    def program(
        self, scene: Scene, node: NodeId, own: NodeProgramId
    ) raises -> NodeProgramId:
        """Return the program a draw runs.

        Args:
            scene: The scene the LODs were read from.
            node: The node the draw hangs from.
            own: The program of the draw's material, or `NO_NODES`.

        Returns:
            The copy with the state of the draw's level, or `own` for a
            draw in no crossfade and for a program that does not read the
            state.

        Raises:
            Error: If the node is not in the scene.
        """
        for at in range(len(self.readers)):
            if self.readers[at] != own.value:
                continue
            var level = self._level(scene, node)
            if level < 0:
                return own
            return NodeProgramId(self.base + level * len(self.readers) + at)
        return own

    def surface(self, own: NodeProgramId, takes: Bool) -> NodeProgramId:
        """Return the program a mesh runs under the frame's contexts.

        Args:
            own: What `program` gave the mesh, or `NO_NODES`.
            takes: Whether the mesh's material can run a program.

        Returns:
            The copy with the contexts joined, or `own` for a frame with no
            context and a material that runs no program.
        """
        if len(self.contexts) == 0 or not takes:
            return own
        # The contexts alone first, for `NO_NODES`, which is minus one.
        return NodeProgramId(self._own_count() + 1 + own.value)

    def _own_count(self) -> Int:
        """Return how many programs come before the ones with contexts."""
        return self.base + 2 * len(self.fading) * len(self.readers)

    def extend(self, scene: Scene, mut programs: NodeProgramStore) raises:
        """Add the copies `program` names to a frame's programs.

        Args:
            scene: The scene the LODs were read from.
            programs: The scene's own programs, in their order.

        Raises:
            Error: If a program's `lodTransition` is not a `float`, or a
                context is not in the store.
        """
        for index in self.fading:
            var progress = scene.lods[index].transition_progress()
            for state in [progress, progress - 1]:  # pragma: no branch
                for reader in self.readers:
                    var copied = programs.programs[reader].copy()
                    copied.set_uniform(LOD_TRANSITION_UNIFORM, state)
                    _ = programs.add(copied^)
        if len(self.contexts) == 0:
            return
        for index in range(-1, self._own_count()):  # pragma: no branch
            var joined = NodeProgram()
            if index >= 0:
                joined = programs.programs[index].copy()
            for context in self.contexts:  # pragma: no branch
                joined = with_context(joined, programs.get(context))
            _ = programs.add(joined^)
