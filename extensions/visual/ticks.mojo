# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The ticks of an axis.

`nice_ticks` picks round values: steps of 1, 2 or 5 times a power of ten.
`tick_text` writes a value with the decimals that its step needs.
"""

from std.math import ceil, floor, isfinite, log10

# The most ticks along one axis.
comptime MAX_TICKS = 50


def nice_ticks(low: Float64, high: Float64, count: Int) raises -> List[Float64]:
    """Return round tick values from low to high.

    Args:
        low: The lowest value of the axis.
        high: The highest, above the lowest.
        count: About how many ticks to give, from 2 to MAX_TICKS.

    Returns:
        The multiples of the step that lie in the range. The step is 1, 2
        or 5 times a power of ten, the smallest that gives `count` ticks
        or fewer.

    Raises:
        Error: If the range is not finite and ascending, or the count is
            not from 2 to MAX_TICKS.
    """
    if not (isfinite(low) and isfinite(high) and high > low):
        raise Error("A tick range must be finite and ascend")
    if count < 2 or count > MAX_TICKS:
        raise Error("Ask for 2 to 50 ticks")
    var step = tick_step(low, high, count)
    var out = List[Float64]()
    var first = ceil(low / step - 1e-9)
    var last = floor(high / step + 1e-9)
    var i = first
    while i <= last:
        out.append(i * step)
        i += 1
    return out^


def tick_step(low: Float64, high: Float64, count: Int) -> Float64:
    """Return the step between the ticks of `nice_ticks`.

    Args:
        low: The lowest value of the axis, finite.
        high: The highest, above the lowest.
        count: About how many ticks to give, 2 or more.

    Returns:
        1, 2 or 5 times a power of ten.
    """
    var raw = (high - low) / Float64(count - 1)
    var power = Float64(10) ** floor(log10(raw))
    for factor in [1.0, 2.0, 5.0]:
        if factor * power >= raw * (1 - 1e-9):
            return factor * power
    return 10 * power


def tick_text(value: Float64, step: Float64) -> String:
    """Return a tick value with the decimals its step needs.

    Args:
        value: The value.
        step: The step between ticks, more than zero.

    Returns:
        The value, rounded to the step's last decimal, such as "0.25" for
        a step of 0.05 and "1500" for a step of 500.
    """
    var decimals = 0
    var unit = Float64(1)
    while decimals < 12 and step * unit < 1 - 1e-9:
        decimals += 1
        unit *= 10
    var scaled = Int(round(abs(value) * unit))
    var sign = String("-") if value < 0 and scaled != 0 else String()
    var digits = String(scaled)
    if decimals == 0:
        return sign + digits
    while digits.byte_length() <= decimals:
        var padded = "0" + digits
        digits = padded^
    var cut = digits.byte_length() - decimals
    return String(sign, digits[byte=:cut], ".", digits[byte=cut:])
