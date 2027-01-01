# Web reports

`extensions/visual/web_report.mojo` writes a report as one HTML file. The file needs no other file, no library and no network, so private data stay on the computer.

## Write a report

```mojo
from extensions.visual.web_report import (
    STATUS_GOOD,
    WebChart,
    web_card,
    web_page,
    web_tile,
)
from std.pathlib import Path

var chart = WebChart("Weight", "kg", 1, [0.0, 1.0, 2.0], ["Mon", "Tue", "Wed"])
chart.add_series("Scale", [80.4, 80.1, 80.2], joined=False)
chart.add_limit("Goal", 78)
var body = web_tile("Weight", "80.2 kg", "3 days", STATUS_GOOD, "steady")
body += web_card("Trend", chart.html())
Path("out/report.html").write_text(web_page("My report", body))
```

The page follows the light or the dark mode of the reader. A pointer on a chart shows the values of that place. The keyboard does this too. Each chart also has its values in a table.

## Parts

| Function | What it gives |
|---|---|
| `web_page(title, body)` | The file |
| `web_card(title, body, wide)` | A part with a title |
| `WebChart` | Up to 3 series of lines or dots, with limits |
| `web_bars(title, unit, decimals, bars)` | A bar for each `WebBar`, from zero |
| `web_tile(label, value, note, status, state)` | One number |
| `web_badge(status, text)` | A status with its mark and its name |
| `web_table(head, rows)` | Rows of text |
| `web_number(value, decimals)` | A number with commas |
| `html_escape(text)` | A text that is safe in HTML |

Two classes of the style sheet put the parts side by side. Put tiles in `<div class="tiles">`, and cards in `<div class="grid-of">`.

## Safety

Each function escapes the texts that it takes, so a name from a file cannot add a tag. `body` is HTML. Make it with these functions, or with `html_escape`.

## Errors

| Case | Functions |
|---|---|
| The places do not ascend, or have no names | `WebChart` |
| A chart has no series, or more than 3 | `html`, `add_series` |
| A series has no number, or a value that is not finite | `add_series` |
| There is no bar, or one is negative | `web_bars` |
| A row does not have a cell for each column | `web_table` |
| The status is not valid | `web_badge`, `web_tile` |
