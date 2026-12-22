# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Rewrites Mojo sources into instrumented copies that report what they run.

A statement gets a `_cov_hit("<module>:<line>")` call inserted on the line
above it, at matching indentation. The mapping back to the original file is the
line number embedded in the probe id, so the instrumented copy is disposable
and only ever lives under `coverage/build/`.
"""

from core.search import first_match
from coverage.scanner import (
    Scanner,
    indent_of,
    _characters,
    _quoted_end,
    _is_else_header,
)

# Decisions whose condition is wrapped so both outcomes become observable.
comptime BRANCH_KEYWORDS = ["if ", "elif ", "while "]

# A `for` loop has no condition to wrap. Its two outcomes are "the body ran"
# and "the sequence was empty", so a counter is bumped inside the body and
# read once the loop has finished.
#
# It is an Int counter and not a Bool flag for a reason that cost a day to
# find: a Bool assigned the constant `True` inside a loop and read after it
# sends the Mojo compiler's dataflow analysis superlinear on nested loops.
# An instrumented sphere took minutes to *compile*; `+= 1` on an Int is not a
# constant assignment, and the same file builds in two seconds.
comptime LOOP_KEYWORD = "for "

# Opt-out for a decision whose second outcome is unreachable rather than
# untested — a loop over a length an invariant already proves is non-zero, say.
# A loop over a literal nonempty `range` or list needs no pragma: see
# `_is_literal_nonempty_loop`.
# Unlike silently dropping a decision, this is visible in the source and shows
# up in review, which is why it is spelled out per line.
comptime PRAGMA_NO_BRANCH = "# pragma: no branch"


@fieldwise_init
struct _LoopCloser(Copyable, Movable):
    """A `for` loop awaiting the probe that runs after its body."""

    var indent: Int
    var id: String
    var flag: String


@fieldwise_init
struct _SourceLine(Copyable, Movable):
    """One physical source line and its original LF, CRLF, or CR terminator."""

    var text: String
    var ending: String


def _physical_lines(source: String) -> List[_SourceLine]:
    """Split physical source lines without treating tabs as line breaks.

    Mojo 1.1 and 1.2 splitlines() also split tabs. Keep line terminators separately:
    a CR or CRLF inside a multiline literal must retain its exact bytes.
    An unterminated final statement gets a newline for any trailing probes.
    """
    var result = List[_SourceLine]()
    var chars = _characters(source)
    var line = String("")
    var index = 0
    while index < len(chars):
        var cp = chars[index]
        if cp == "\r" or cp == "\n":
            var ending = cp.copy()
            if cp == "\r" and index + 1 < len(chars):
                if chars[index + 1] == "\n":
                    ending += "\n"
                    index += 1
            result.append(_SourceLine(line^, ending^))
            line = String("")
        else:
            line += cp
        index += 1
    if line != "":
        result.append(_SourceLine(line^, String("\n")))
    return result^


struct Instrumented(Movable):
    """An instrumented source file and the original lines it can report on."""

    var text: String
    var lines: List[Int]
    var branches: List[Int]
    # Parallel to `branches`: how many individual conditions that decision was
    # split into, or 0 when it is a single condition or a loop.
    var conditions: List[Int]

    def __init__(
        out self,
        var text: String,
        var lines: List[Int],
        var branches: List[Int],
        var conditions: List[Int],
    ):
        """Store the rewritten text with its executable and decision lines."""
        self.text = text^
        self.lines = lines^
        self.branches = branches^
        self.conditions = conditions^


def _substring(line: String, start: Int, end: Int) -> String:
    """Return the codepoints of `line` in the half-open range [start, end).

    Mojo has no string slicing, so the range is accumulated by hand.
    """
    var out = String("")
    var index = 0
    for cp in line.codepoint_slices():
        if index >= start and index < end:
            out += String(cp)
        index += 1
    return out^


def _codepoint_count(line: String) -> Int:
    """Return the number of codepoints in `line`."""
    var count = 0
    for _ in line.codepoint_slices():
        count += 1
    return count


def _statement_colon(line: String) -> Int:
    """Return the index of the colon ending a block header, or -1 if absent.

    Colons inside brackets (type annotations, dict literals), inside string
    literals, or after a `#` comment do not end the header.
    """
    var chars = _characters(line)
    var depth = 0
    var index = 0
    var found = -1
    while index < len(chars):
        var cp = chars[index]
        if cp == '"' or cp == "'":
            var end = _quoted_end(chars, index)
            if end < 0:
                break
            index = end
            continue
        if cp == "#":
            while (
                index < len(chars)
                and chars[index] != "\n"
                and chars[index] != "\r"
            ):
                index += 1
            continue
        if cp == "(" or cp == "[" or cp == "{":
            depth += 1
        elif cp == ")" or cp == "]" or cp == "}":
            depth -= 1
        elif cp == ":" and depth == 0:
            found = index
        index += 1
    return found


def _strip_comment(line: String) -> String:
    """Return `line` with any trailing `#` comment removed.

    Joining the physical lines of a multi-line header would otherwise push the
    code after a comment onto the same line, commenting it out.
    """
    var chars = _characters(line)
    var out = String("")
    var index = 0
    while index < len(chars):
        var cp = chars[index]
        if cp == '"' or cp == "'":
            var end = _quoted_end(chars, index)
            if end < 0:
                # Trailing whitespace still belongs to an unfinished literal.
                return out + _substring(line, index, len(chars))
            out += _substring(line, index, end)
            index = end
            continue
        if cp == "#":
            while (
                index < len(chars)
                and chars[index] != "\n"
                and chars[index] != "\r"
            ):
                index += 1
            continue
        out += cp
        index += 1
    return String(out.rstrip())


def _literal_count(text: String) -> Int:
    """Return the value of a run of at most ten ASCII digits, or -1."""
    if text.byte_length() == 0 or text.byte_length() > 10:
        return -1
    var value = 0
    for byte in text.as_bytes():
        if byte < UInt8(ord("0")) or byte > UInt8(ord("9")):
            return -1
        value = value * 10 + Int(byte - UInt8(ord("0")))
    return value


def _is_name_byte(byte: UInt8) -> Bool:
    """Return True if `byte` can be part of a Mojo name."""
    return (
        (byte >= UInt8(ord("a")) and byte <= UInt8(ord("z")))
        or (byte >= UInt8(ord("A")) and byte <= UInt8(ord("Z")))
        or (byte >= UInt8(ord("0")) and byte <= UInt8(ord("9")))
        or byte == UInt8(ord("_"))
    )


def _binds_range(line: String) -> Bool:
    """Return True if one line may bind the name `range`.

    Only the whole name counts: `ranged`, `node_range` and `self.range`
    bind other names. A doubtful line counts as a binding.
    """
    var text = String(line.strip())
    var bytes = text.as_bytes()
    var at = text.find("range").or_else(-1)
    while at >= 0:
        var end = at + 5
        var whole = (at == 0 or not _is_name_byte(bytes[at - 1])) and (
            end >= len(bytes) or not _is_name_byte(bytes[end])
        )
        if whole and (at == 0 or bytes[at - 1] != UInt8(ord("."))):
            var left = String(text[byte=0:at].rstrip())
            var right = String(text[byte=end:].lstrip())
            for word in ["def", "fn", "var", "comptime", "ref", "for", "as"]:
                if left == word or left.endswith(" " + word):
                    return True
            # An import list, on one line or as a line of its own.
            if (left.startswith("from ") and " import " in left) or (
                left == "" and right.startswith(",")
            ):
                return True
            # A parameter, or an assignment at the start of a statement.
            if right.startswith(":") and (
                left == "" or left.endswith("(") or left.endswith(",")
            ):
                return True
            if (
                left == ""
                and right.startswith("=")
                and not right.startswith("==")
            ):
                return True
        at = text.find("range", at + 1).or_else(-1)
    return False


def _defines_range(source: String) -> Bool:
    """Return True if `source` may bind its own `range`.

    A module that does cannot have its `range(3)` trusted to run.
    """
    for line in source.splitlines():
        if _binds_range(String(line)):
            return True
    return False


def _is_literal_nonempty_loop(header: String, builtin_range: Bool) -> Bool:
    """Return True if a `for` header iterates a literal that cannot be empty.

    Such a loop has no reachable empty outcome, so it needs no branch entry,
    as if it carried `# pragma: no branch`. Only the builtin `range` with
    literal bounds, such as `range(3)` or `range(1, 22)`, and a list literal
    with an element and no comprehension or unpacking qualify.

    Args:
        header: The complete `for ...:` header, comment-stripped.
        builtin_range: False when the module may rebind `range`.

    Returns:
        True when the iterable is a literal nonempty range or list.
    """
    var colon = _statement_colon(header)
    if colon < 0:
        return False
    var text = String(_substring(header, 0, colon).strip())
    var at = text.find(" in ").or_else(-1)
    if not text.startswith(LOOP_KEYWORD) or at < 0:
        return False
    var iterable = String(text[byte = at + 4 :].strip())
    if iterable.startswith("[") and iterable.endswith("]"):
        var inside = String(iterable[byte = 1 : iterable.byte_length() - 1])
        var items = String(inside.strip())
        return (
            items.byte_length() > 0
            and not items.startswith("*")
            and ",*" not in items.replace(" ", "")
            and " for " not in inside
        )
    if not (
        builtin_range
        and iterable.startswith("range(")
        and iterable.endswith(")")
    ):
        return False
    var bounds = iterable[byte = 6 : iterable.byte_length() - 1].split(",")
    if len(bounds) == 1:
        return _literal_count(String(bounds[0].strip())) > 0
    if len(bounds) != 2:
        return False
    var low = _literal_count(String(bounds[0].strip()))
    return low >= 0 and low < _literal_count(String(bounds[1].strip()))


def _branch_keyword(stripped: String) -> String:
    """Return the decision keyword `stripped` begins with, or an empty string.
    """
    comptime for keyword in BRANCH_KEYWORDS:
        if stripped.startswith(keyword):
            return String(keyword)
    return String("")


def _word_at(chars: List[String], start: Int, word: String) raises -> Bool:
    """Return True if `word` appears in `chars` beginning at `start`."""
    var offset = 0
    for cp in word.codepoint_slices():
        if start + offset >= len(chars) or chars[start + offset] != cp:
            return False
        offset += 1
    return True


def _token_boundary(ch: String) -> Bool:
    """Return True for whitespace or a delimiter next to a logical keyword."""
    return ch in " \t\r\n()[]{}"


def _separator_at(chars: List[String], index: Int) raises -> String:
    """Return a top-level expression keyword with surrounding spaces.

    Token boundaries accept tabs and adjacent parentheses, but not identifiers
    such as `android` or `original`. The caller keeps quoted text opaque.
    """
    if index > 0 and not _token_boundary(chars[index - 1]):
        return String("")
    for word in [String("and"), String("or"), String("if")]:
        var end = index + _codepoint_count(word)
        if _word_at(chars, index, word):
            if end == len(chars) or _token_boundary(chars[end]):
                return " " + word + " "
    return String("")


def split_conditions(condition: String) raises -> List[String]:
    """Split `condition` into operands and the operators between them.

    Returns alternating entries: operand, operator, operand, ... Only
    top-level `and`, `or` and `if` keywords split. Calls, indexing
    and string literals stay intact.
    The wrapper visits complete parenthesized groups separately.

    Args:
        condition: The decision's condition text.

    Returns:
        Alternating operand and operator segments.

    Raises:
        Error: Never; present to match the helpers it calls.
    """
    var chars = _characters(condition)
    var parts = List[String]()
    var current = String("")
    var depth = 0
    var index = 0

    while index < len(chars):
        var ch = chars[index]
        if ch == '"' or ch == "'":
            var end = _quoted_end(chars, index)
            if end < 0:
                end = len(chars)
            current += _substring(condition, index, end)
            index = end
            continue
        if ch == "(" or ch == "[" or ch == "{":
            depth += 1
        elif ch == ")" or ch == "]" or ch == "}":
            depth -= 1
        elif depth == 0:
            var separator = _separator_at(chars, index)
            if separator != "":
                parts.append(String(current.strip()))
                parts.append(separator)
                current = String("")
                var consumed = 0
                for _ in separator.codepoint_slices():
                    consumed += 1
                index += consumed - 2
                continue
        current += ch
        index += 1

    parts.append(String(current.strip()))
    return parts^


def _is_group(condition: String) raises -> Bool:
    """Return True when one parenthesis pair encloses the entire expression.

    `(a or b) == c` is one comparison, not a Boolean group. Parentheses in
    calls, subscripts and quoted strings must not change that classification.
    """
    if not condition.startswith("("):
        return False
    var chars = _characters(condition)
    var depth = 0
    var index = 0
    while index < len(chars):
        var cp = chars[index]
        if cp == '"' or cp == "'":
            var end = _quoted_end(chars, index)
            if end < 0:
                return False
            index = end
            continue
        if cp == "(" or cp == "[" or cp == "{":
            depth += 1
        elif cp == ")" or cp == "]" or cp == "}":
            depth -= 1
            if depth == 0:
                return cp == ")" and index == len(chars) - 1
        index += 1
    return False


def _wrap_leaf(
    condition: String,
    id: String,
    mut count: Int,
    frame: String,
    stem: String,
    immediate: Bool = False,
) -> String:
    """Wrap one opaque expression, using immediate truth only under not."""
    var result = (
        stem
        + ("immediate(" if immediate else "leaf(")
        + condition
        + ", "
        + frame
        + ', "'
        + id
        + "."
        + String(count)
        + '", '
        + String(count)
        + ")"
    )
    count += 1
    return result^


def _node_check(
    left: String, right: String, native: String, rewritten: String, stem: String
) -> String:
    """Name one `and`/`or` operator's native and instrumented result types.

    `type_of` does not evaluate its operand. The runtime compares the types
    when the enclosing function is instantiated.
    """
    return (
        stem
        + "node[type_of("
        + left
        + "), type_of("
        + right
        + "), type_of("
        + native
        + "), type_of("
        + rewritten
        + ")]()"
    )


# The longest operator text that a right probe repeats.
comptime _RIGHT_TEXT_BYTES = 256


def _direct(wrapped: String, added: Int, stem: String) -> Bool:
    """Return True if an instrumented operand is one leaf probe.

    Grouping parentheses can enclose it. A negation or an operator cannot.
    """
    if added != 1:
        return False
    var text = String(wrapped.lstrip("("))
    return text.startswith(stem + "leaf(")


def _as_right(wrapped: String, native: String, stem: String) -> String:
    """Probe a right operand with the operator's native result type.

    A one-type operator owns its right operand. The `right` probe gets that
    copy or move from Mojo, when Mojo evaluates the operand. `type_of` does not
    evaluate the operator.
    """
    var text = wrapped.copy()
    var at = text.find(stem + "leaf(").or_else(-1)
    return (
        String(text[byte=:at])
        + stem
        + "right[type_of("
        + native
        + ")]().of("
        + String(text[byte = at + (stem + "leaf(").byte_length() :])
    )


def _fold_operators(
    operands: List[String],
    wrapped: List[String],
    direct: List[Bool],
    separator: String,
    stem: String,
    mut checks: List[String],
) -> List[String]:
    """Fold one precedence level left to right, as Mojo groups it.

    Args:
        operands: The original operand texts at this level.
        wrapped: The instrumented operand texts, in step with `operands`.
        direct: Whether each instrumented operand is one leaf probe.
        separator: The operator with its surrounding spaces.
        stem: An evaluation-helper prefix absent from the source.
        checks: Receives one type check per operator.

    Returns:
        The original and the instrumented text of the whole chain.
    """
    var native = operands[0].copy()
    var rewritten = wrapped[0].copy()
    for index in range(1, len(operands)):
        var next_native = native + separator + operands[index]
        var right = wrapped[index].copy()
        # A right probe repeats the operator's text, and each later operator
        # check repeats the probe. A long chain would grow by its cube, so
        # only an operator of at most `_RIGHT_TEXT_BYTES` gets a right probe.
        # A later operand keeps the plain probe: a one-type operator then
        # refuses a retained right operand instead of copying it falsely.
        if direct[index] and next_native.byte_length() <= _RIGHT_TEXT_BYTES:
            right = _as_right(right, next_native, stem)
        var next_rewritten = rewritten + separator + right
        checks.append(
            _node_check(
                native, operands[index], next_native, next_rewritten, stem
            )
        )
        native = next_native^
        rewritten = next_rewritten^
    return [native^, rewritten^]


def _wrap_leaves(
    condition: String,
    id: String,
    mut count: Int,
    frame: String,
    stem: String,
    mut checks: List[String],
    immediate: Bool = False,
) raises -> String:
    """Wrap Boolean leaves, retaining every logical operator and group.

    Only the decision's Boolean grammar is traversed. An atomic call, index,
    comparison or arithmetic expression stays intact, even if it contains a
    Boolean expression used as an argument or value. No leaf is duplicated
    in evaluated code. Each `and`/`or` operator also gets an unevaluated type
    check, because Mojo selects its truth semantics from the operand types.
    Immediate truth follows grouping parentheses, but stops at and/or nodes.
    """
    var parts = split_conditions(condition)
    # Conditional expressions bind less tightly than Boolean operators.
    # Keep them opaque, including any leading `not`, rather than change which
    # arm runs or move a logical operator across the conditional expression.
    for index in range(1, len(parts), 2):
        if parts[index] == " if ":
            return _wrap_leaf(
                String(condition.strip()), id, count, frame, stem, immediate
            )
    if len(parts) > 1:
        # `and` binds more tightly than `or`; each level groups left to right.
        var terms = List[String]()
        var wrapped_terms = List[String]()
        var direct_terms = List[Bool]()
        var operands = List[String]()
        var wrapped = List[String]()
        var direct = List[Bool]()
        for index in range(0, len(parts), 2):
            operands.append(parts[index].copy())
            var before = count
            var probe = _wrap_leaves(
                parts[index], id, count, frame, stem, checks, False
            )
            direct.append(_direct(probe, count - before, stem))
            wrapped.append(probe^)
            if index + 1 == len(parts) or parts[index + 1] == " or ":
                var term = _fold_operators(
                    operands, wrapped, direct, String(" and "), stem, checks
                )
                terms.append(term[0].copy())
                wrapped_terms.append(term[1].copy())
                direct_terms.append(len(operands) == 1 and direct[0])
                operands.clear()
                wrapped.clear()
                direct.clear()
        var whole = _fold_operators(
            terms, wrapped_terms, direct_terms, String(" or "), stem, checks
        )
        return whole[1].copy()
    var text = parts[0].copy()
    if _is_group(text):
        var inner = _substring(text, 1, _codepoint_count(text) - 1)
        return (
            "("
            + _wrap_leaves(inner, id, count, frame, stem, checks, immediate)
            + ")"
        )
    var chars = _characters(text)
    if len(chars) > 3 and _word_at(chars, 0, String("not")):
        if _token_boundary(chars[3]):
            var inner = _substring(text, 3, len(chars))
            return "not " + _wrap_leaves(
                inner, id, count, frame, stem, checks, True
            )
    return _wrap_leaf(text, id, count, frame, stem, immediate)


struct Wrapped(Movable):
    """A rewritten decision header and how many conditions it now reports."""

    var text: String
    var conditions: Int

    def __init__(out self, var text: String, conditions: Int):
        """Store the rewritten header text and its condition count."""
        self.text = text^
        self.conditions = conditions


def _wrap_condition(
    line: String,
    keyword: String,
    id: String,
    frame: String = "_cov_eval_state0",
    stem: String = "_cov_eval_",
    branch: String = "_cov_branch",
) raises -> Wrapped:
    """Return `line` with its decision and each condition wrapped for probing.

    The whole decision is wrapped for decision coverage, and when it is a
    compound of `and`/`or` operands each operand is wrapped too, giving
    condition coverage. Wrapping only the leaves preserves both operator
    precedence and short-circuit evaluation.

    Args:
        line: The physical or joined logical header line.
        keyword: The decision keyword the line begins with.
        id: Probe id for the decision; conditions get `id.0`, `id.1`, ...
        frame: The private operand buffer in this function invocation.
        stem: An evaluation-helper prefix absent from the source.
        branch: A branch-helper alias absent from the source.

    Returns:
        The rewritten line, unchanged if it holds no usable condition.

    Raises:
        Error: If the complete UTF-8 evaluation record would exceed 512 bytes.
    """
    var colon = _statement_colon(line)
    if colon < 0:
        return Wrapped(String(line), 0)

    var indent = indent_of(line)
    var condition_start = indent + _codepoint_count(keyword)
    var condition = String(
        _strip_comment(_substring(line, condition_start, colon)).strip()
    )
    if condition == "":
        return Wrapped(String(line), 0)
    # `while True:` is a loop, not a decision: a literal condition has exactly
    # one outcome, so reporting the other as "never evaluated" is noise.
    if condition == "True" or condition == "False":
        return Wrapped(String(line), 0)

    var conditions = 0
    var checks = List[String]()
    var rebuilt = _wrap_leaves(condition, id, conditions, frame, stem, checks)
    # The decision already measures a single leaf, including a negated leaf.
    # Keep its original spelling, including redundant grouping and whitespace.
    if conditions == 1:
        rebuilt = condition.copy()
        conditions = 0

    # Everything from the colon onward is kept so trailing comments survive.
    var tail = _substring(line, colon, _codepoint_count(line))
    if conditions == 0:
        return Wrapped(
            " " * indent
            + keyword
            + branch
            + '("'
            + id
            + '", '
            + rebuilt
            + ")"
            + tail,
            0,
        )
    # A pipe guarantees indivisible writes only through POSIX PIPE_BUF's
    # portable minimum. Refuse unsupported widths instead of losing probes.
    if id.byte_length() + conditions + 14 > 512:
        raise Error(
            "Coverage evaluation exceeds the 512-byte atomic record limit: "
            + id
        )
    return Wrapped(
        " " * indent
        + keyword
        + stem
        + "begin("
        + frame
        + ", "
        + String(conditions)
        + ") and "
        + stem
        + "finish("
        + stem
        + "truth["
        + " and ".join(checks)
        + "]("
        + rebuilt
        + "), "
        + frame
        + ', "'
        + id
        + '")'
        + tail,
        conditions,
    )


def _opens_top_level_block(line: String) -> Bool:
    """Return True if `line` starts a top-level definition or decorator."""
    if indent_of(line) != 0:
        return False
    var stripped = String(line.strip())
    return (
        stripped.startswith("def ")
        or stripped.startswith("__async def ")
        or stripped.startswith("struct ")
        or stripped.startswith("trait ")
        or stripped.startswith("@")
    )


def _close_loops(
    mut out: String, mut closers: List[_LoopCloser], indent: Int, branch: String
) raises:
    """Emit the trailing probe for every loop whose body has just ended.

    Reading the flag after the loop is what makes the empty-sequence outcome
    observable; nothing inside the body could report it.
    """
    while len(closers) > 0:
        var last = closers[len(closers) - 1].copy()
        if last.indent < indent:
            break
        _ = closers.pop()
        out += (
            " " * last.indent
            + "_ = "
            + branch
            + '("'
            + last.id
            + '", '
            + last.flag
            + " > 0)\n"
        )


def _body_indent(
    source_lines: List[_SourceLine], after: Int, header: String
) raises -> Int:
    """Find a block's actual indentation after its complete logical header.

    Blank lines and comments do not establish a suite's indentation. Inspect
    only the first statement, so indentation inside its literals cannot count.
    Inline suites are not supported and must fail before probes are emitted.
    """
    var colon = _statement_colon(header)
    var tail = _substring(header, colon + 1, _codepoint_count(header))
    if String(_strip_comment(tail).strip()) != "":
        raise Error("Coverage does not support inline loop or loop-else bodies")
    for index in range(after, len(source_lines)):
        var line = source_lines[index].text.copy()
        var stripped = String(line.strip())
        if stripped == "" or stripped.startswith("#"):
            continue
        var indent = indent_of(line)
        if indent > indent_of(header):
            return indent
        break
    raise Error("Coverage loop or loop-else requires an indented body")


def _emit_loop(
    mut out: String,
    mut branches: List[Int],
    mut conditions: List[Int],
    mut closers: List[_LoopCloser],
    header: String,
    ending: String,
    body_indent: Int,
    number: Int,
    module: String,
    branch: String,
    loop_stem: String,
):
    """Emit a `for` loop's counter, its header, and the probe on entry.

    Used for a header that fit on one line and for one joined from several,
    so the two cannot drift apart. The closer that reads the counter after
    the loop is queued for `_close_loops` to emit when the body ends.

    Args:
        out: Destination text.
        branches: Decision lines, appended to.
        conditions: Condition counts, appended to in step with `branches`.
        closers: Loops awaiting their trailing probe.
        header: The complete `for ...:` line, already comment-stripped if it
            was joined from several physical lines.
        ending: The final header line's original line terminator.
        body_indent: The actual indentation of the first body statement.
        number: The source line the header started on.
        module: Probe id prefix.
        branch: A branch-helper alias absent from the source.
        loop_stem: A loop-counter prefix absent from the source.
    """
    var flag = loop_stem + String(number)
    var id = module + ":" + String(number)
    branches.append(number)
    conditions.append(0)
    var indent = indent_of(header)
    out += " " * indent + "var " + flag + " = 0\n"
    out += header + ending
    # Bumped on entry, so a body that returns still reports the sequence was
    # non-empty.
    out += " " * body_indent + flag + " += 1\n"
    out += " " * body_indent + "_ = " + branch + '("' + id + '", True)\n'
    closers.append(_LoopCloser(indent, id, flag))


def _fresh_name(var name: String, source: String) -> String:
    """Return a generated name or prefix absent from the entire source.

    Checking the full text also protects nested scopes, parameters, imported
    names, generic callbacks, and longer identifiers sharing the prefix.
    """
    while name in source:
        name += "_"
    return name^


def instrument(source: String, module: String) raises -> Instrumented:
    """Return `source` rewritten with line probes for the module named `module`.

    Args:
        source: The original file's full text.
        module: Name embedded in probe IDs, at most 480 UTF-8 bytes.

    Returns:
        The instrumented text, the executable line numbers, and the lines
        holding decisions whose outcomes are tracked.

    Raises:
        Error: If the module ID exceeds 480 UTF-8 bytes, or a complete
            evaluation record would exceed 512 bytes including its newline, or a
            loop or loop-else body is inline or has no indented statement.
    """
    if module.byte_length() + 32 > 512:
        raise Error(
            "Coverage module ID exceeds the 512-byte atomic record limit"
        )
    var scanner = Scanner()
    var stem = _fresh_name(String("_cov_eval_"), source)
    var hit = _fresh_name(String("_cov_hit"), source)
    var branch = _fresh_name(String("_cov_branch"), source)
    var loop_stem = _fresh_name(String("_cov_loop_"), source)
    var builtin_range = not _defines_range(source)
    var declarations = List[String]()
    var used_frames = List[Int]()
    var out = String("")
    var lines = List[Int]()
    var branches = List[Int]()
    var conditions = List[Int]()
    var number = 0
    var import_emitted = False

    # A decision header whose colon lies on a later line is accumulated here
    # until it is complete, then emitted as one logical line. Without this the
    # decision would be dropped from the manifest entirely, quietly shrinking
    # the denominator instead of showing up as a gap.
    var pending = String("")
    var pending_ending = String("\n")
    var pending_line = 0
    var pending_keyword = String("")
    # A `for` header can span lines too, and a pragma may sit on any of them,
    # so both are tracked for the whole logical header rather than its first
    # physical line. Getting that wrong emitted a loop prologue into the
    # middle of a `range(` argument list.
    var pending_is_loop = False
    var pending_excluded = False
    var pending_frame = -1
    var closers = List[_LoopCloser]()

    var source_lines = _physical_lines(source)
    for raw in source_lines:
        var line = raw.text.copy()
        var ending = raw.ending.copy()
        number += 1

        # Ask before scanning: the line closing a docstring reports False
        # afterwards, and prose must never be read as a declaration.
        var was_prose = scanner.in_docstring()
        var was_continuation = scanner.in_continuation()
        var executable = scanner.is_executable(line)

        # The import cannot precede a module docstring, which must stay the
        # file's first expression, so it goes just above the first definition.
        if not import_emitted and not was_prose and not was_continuation:
            if _opens_top_level_block(line):
                out += (
                    "from coverage.runtime import hit as "
                    + hit
                    + ", branch as "
                    + branch
                    + ", begin as "
                    + stem
                    + "begin, leaf as "
                    + stem
                    + "leaf, immediate as "
                    + stem
                    + "immediate, finish as "
                    + stem
                    + "finish, buffer as "
                    + stem
                    + "buffer, right as "
                    + stem
                    + "right, truth as "
                    + stem
                    + "truth, node as "
                    + stem
                    + "node\n"
                )
                import_emitted = True

        if scanner.entry_indent >= 0:
            var declaration = (
                " " * scanner.entry_indent
                + "var "
                + stem
                + "state"
                + String(scanner.entry_number)
                + " = "
                + stem
                + "buffer()\n"
            )
            while len(declarations) <= scanner.entry_number:
                declarations.append(String(""))
            declarations[scanner.entry_number] = declaration.copy()
            out += declaration

        # Still accumulating a header split over several physical lines.
        if pending != "":
            pending_excluded = pending_excluded or PRAGMA_NO_BRANCH in line
            # A triple-quoted literal can contain newlines, comments and
            # indentation. Keep those bytes until the whole header is parsed.
            if (
                '"""' in pending
                or "'''" in pending
                or '"""' in line
                or "'''" in line
            ):
                pending += pending_ending + line
            else:
                pending += " " + _strip_comment(String(line.strip()))
            pending_ending = ending.copy()
            if _statement_colon(pending) >= 0:
                var body_indent = 0
                if pending_is_loop:
                    body_indent = _body_indent(source_lines, number, pending)
                if pending_excluded or (
                    pending_is_loop
                    and _is_literal_nonempty_loop(pending, builtin_range)
                ):
                    out += pending + ending
                elif pending_is_loop:
                    _emit_loop(
                        out,
                        branches,
                        conditions,
                        closers,
                        pending,
                        ending,
                        body_indent,
                        pending_line,
                        module,
                        branch,
                        loop_stem,
                    )
                else:
                    var id = module + ":" + String(pending_line)
                    var joined = _wrap_condition(
                        pending,
                        pending_keyword,
                        id,
                        stem + "state" + String(pending_frame),
                        stem,
                        branch,
                    )
                    if joined.text != pending:
                        branches.append(pending_line)
                        conditions.append(joined.conditions)
                        if joined.conditions > 0:
                            used_frames.append(pending_frame)
                    out += joined.text + ending
                pending = String("")
            continue

        # A significant line at or left of a loop's own column ends its body.
        var significant = (
            not was_prose
            and not was_continuation
            and String(line.strip()) != ""
            and not String(line.strip()).startswith("#")
        )
        if significant:
            var indent = indent_of(line)
            var is_else = _is_else_header(line)
            # Close nested loops before an else, but keep its own for header
            # adjacent. Its empty-sequence probe belongs inside the else body:
            # it must run even when that body returns or raises. A break skips
            # this probe, but the loop entry has already reported True.
            _close_loops(out, closers, indent + Int(is_else), branch)
            if is_else and len(closers) > 0:
                if closers[len(closers) - 1].indent == indent:
                    var closer = closers.pop()
                    var body_indent = _body_indent(source_lines, number, line)
                    out += line + ending
                    out += (
                        " " * body_indent
                        + "_ = "
                        + branch
                        + '("'
                        + closer.id
                        + '", '
                        + closer.flag
                        + " > 0)\n"
                    )
                    continue

        if executable:
            lines.append(number)
            out += " " * indent_of(line)
            out += hit + '("' + module + ":" + String(number) + '")\n'

        var excluded = PRAGMA_NO_BRANCH in line

        if significant and String(line.strip()).startswith(LOOP_KEYWORD):
            if _statement_colon(line) < 0:
                # The header continues on the next line; decide about the
                # pragma once all of it has been seen.
                pending = _strip_comment(line)
                pending_ending = ending.copy()
                pending_line = number
                pending_is_loop = True
                pending_excluded = excluded
                continue
            var body_indent = _body_indent(source_lines, number, line)
            if not excluded and not _is_literal_nonempty_loop(
                _strip_comment(line), builtin_range
            ):
                _emit_loop(
                    out,
                    branches,
                    conditions,
                    closers,
                    line,
                    ending,
                    body_indent,
                    number,
                    module,
                    branch,
                    loop_stem,
                )
                continue

        # `elif` never takes a line probe but is still a decision, so branch
        # detection is deliberately independent of `executable`.
        var emitted = String(line)
        if not was_prose and not was_continuation and not excluded:
            var keyword = _branch_keyword(String(line.strip()))
            if keyword != "":
                if _statement_colon(line) < 0:
                    # The condition continues on the next line.
                    pending = _strip_comment(line)
                    pending_ending = ending.copy()
                    pending_line = number
                    pending_keyword = keyword^
                    pending_frame = scanner.function_number()
                    pending_is_loop = False
                    pending_excluded = False
                    continue
                var id = module + ":" + String(number)
                var wrapped = _wrap_condition(
                    line,
                    keyword,
                    id,
                    stem + "state" + String(scanner.function_number()),
                    stem,
                    branch,
                )
                if wrapped.text != line:
                    branches.append(number)
                    conditions.append(wrapped.conditions)
                    if wrapped.conditions > 0:
                        used_frames.append(scanner.function_number())
                    emitted = wrapped.text.copy()

        out += emitted + ending

    # An unterminated header is emitted verbatim rather than silently dropped.
    if pending != "":
        out += pending + pending_ending

    # Loops running to the end of the file still need their trailing probe.
    _close_loops(out, closers, 0, branch)

    # Only compound decisions need a buffer. Unused declarations disappear.
    for frame in range(len(declarations)):
        if first_match(used_frames, frame) < 0 and declarations[frame] != "":
            out = out.replace(declarations[frame], "")
    return Instrumented(out^, lines^, branches^, conditions^)
