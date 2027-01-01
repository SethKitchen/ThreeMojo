# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Find optional, externally owned drawing fixtures without bundling them."""

from std.os import getenv
from std.pathlib import Path


def fixture_path(relative: String) raises -> String:
    """Return the local fixture path or an empty string when unconfigured.

    Args:
        relative: The path within the external fixture directory.

    Returns:
        The path to the file, or an empty string when no corpus is present.

    Raises:
        Error: If a configured corpus is missing a requested fixture.
    """
    var root = getenv("THREEMOJO_DRAFTING_FIXTURES", "")
    if root == "":
        print("External drawing check not run:", relative)
        return String("")
    var path = root + "/" + relative
    if Path(path).exists():
        return path
    raise Error("Missing requested drawing fixture: " + path)


def sample_path(name: String) raises -> String:
    """Return a path in the external drawing fixture directory.

    Args:
        name: The sample name.

    Returns:
        The path from `fixture_path`.

    Raises:
        Error: If the configured sample is absent.
    """
    return fixture_path("samples/" + name)
