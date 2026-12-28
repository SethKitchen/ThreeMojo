# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A file tree in a temporary directory, for the tests of the project tools."""

from std.collections import Set
from std.os import listdir, makedirs, remove, rmdir
from std.os.path import isdir, isfile, islink, realpath
from std.pathlib import Path
from std.tempfile import mkdtemp

from tools._imports import mojo_files
from tools._process import ProcessResult, run_program


struct Tree(Movable):
    """Files in a temporary directory."""

    var root: String
    """The directory."""

    def __init__(out self) raises:
        """Make an empty directory."""
        self.root = mkdtemp(prefix="test tool tree ")

    def write(self, relative: String, text: String) raises:
        """Write a file, and make its directories."""
        var slash = relative.rfind("/").or_else(-1)
        if slash > 0:
            makedirs(
                self.root + "/" + String(relative[byte=:slash]), exist_ok=True
            )
        Path(self.root + "/" + relative).write_text(text)

    def remove(self, relative: String) raises:
        """Remove a file."""
        _remove_all(self.root + "/" + relative)

    def known(self) -> Set[String]:
        """Return the tree's `.mojo` files."""
        var found = Set[String]()
        for path in mojo_files(self.root):
            found.add(path)
        return found^

    def read(self, relative: String) raises -> String:
        """Return a file's text."""
        return Path(self.root + "/" + relative).read_text()

    def git(self, arguments: List[String]) raises -> ProcessResult:
        """Run git in the tree, which must succeed."""
        var command: List[String] = [
            "git",
            "-c",
            "user.name=Test",
            "-c",
            "user.email=test@example.invalid",
            "-c",
            "commit.gpgsign=false",
        ]
        command.extend(arguments.copy())
        var result = run_program(command, 30, directory=self.root)
        if result.status != 0:
            raise Error("git failed: " + result.output)
        return result^

    def commit(self) raises:
        """Commit every file, in a new repository the first time.

        One shell runs the three git programs, without the hook templates
        and the automatic maintenance: a process start is slow on a Mac.
        """
        var script = (
            "[ -e .git ] || git init -q --template= || exit 1\n"
            "git add -A || exit 1\n"
            "exec git -c user.name=Test -c user.email=test@example.invalid"
            " -c commit.gpgsign=false -c gc.auto=0 -c maintenance.auto=false"
            " commit -qm fixture --allow-empty"
        )
        var result = run_program(["sh", "-c", script], 30, directory=self.root)
        if result.status != 0:
            raise Error("git failed: " + result.output)

    def close(self) raises:
        """Remove the tree. A test calls it last, which also keeps the tree
        alive until the test ends."""
        _remove_all(self.root)


def _remove_all(path: String):
    """Remove a file, a link or a directory tree, as `rm -rf` does.

    The tests remove many trees, and a removal in this process is faster
    than a `rm` process. A link is removed and not followed. An entry that
    cannot be removed stays, and the other entries are still removed.
    """
    try:
        if isdir(path) and not islink(path):
            for name in listdir(path):
                _remove_all(path + "/" + name)
            rmdir(path)
        else:
            remove(path)
    except:
        pass


def tool_mojo() raises -> String:
    """Return the compiler that builds the project tools, as the Makefile's
    `TOOL_MOJO` chooses it, with an absolute path."""
    if isfile(".venv/bin/mojo"):
        return realpath(".venv/bin/mojo")
    return "mojo"


def copy_suite_runner(
    tree: Tree, var extra: List[String] = List[String]()
) raises:
    """Give a project the built suite runner and the files it runs.

    The runner is built once in the repository. The project gets it and its
    sources with their times, so `tools/tool.sh` there does not build again.

    Args:
        tree: The project.
        extra: More repository files to copy into the project's `tools/`.
    """
    var built = run_program(
        ["sh", "tools/tool.sh", tool_mojo(), "--build", "run_suite"], 120
    )
    if built.status != 0:
        raise Error("cannot build the suite runner: " + built.output)
    var copy: List[String] = [
        "cp",
        "-p",
        "tools/tool.sh",
        "tools/run_suite.mojo",
        "tools/_process.mojo",
        "tools/_text.mojo",
    ]
    copy.extend(extra^)
    makedirs(tree.root + "/tools", exist_ok=True)
    makedirs(tree.root + "/.cache", exist_ok=True)
    copy.append(tree.root + "/tools/")
    var copied = run_program(copy, 10)
    if copied.status != 0:
        raise Error("cannot copy the suite runner: " + copied.output)
    # Links to the built tools, and not copies: there are many of them. A
    # temporary directory on another disk cannot have links to them.
    var cache = tree.root + "/.cache/"
    var linked = run_program(["cp", "-Rpl", ".cache/tools", cache], 10)
    if linked.status != 0:
        _ = run_program(["cp", "-Rp", ".cache/tools", cache], 10)
