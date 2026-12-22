# Mojo compiler faults

Mojo 1.3.0 has two faults that build a wrong program with no error. The project works around both. Build with `--num-threads 1`, and give every field a value before a loop inside a loop names `self`.

## Affects

| Fault | Toolchain | Workaround |
|---|---|---|
| A field with no value is destroyed in `__init__` | 1.3.0 (`421b1046`), Linux, x86-64 | Fill local variables. Then move them into the fields. |
| A live comparison is deleted | 1.3.0 (`421b1046`), Linux, x86-64 | `--num-threads 1` |

Neither fault is checked on macOS. Check both again when the pin moves.

## A field with no value is destroyed

This happens in an `__init__` that has a loop inside a loop. The outer loop names `self` before the last field has a value. The first store to each later field then runs the destructor on the memory that was there.

```mojo
def __init__(out self, count: Int):
    self.a = List[Int]()
    for i in range(count):
        for j in range(3):
            self.a.append(i * j)      # names self inside the loops
    self.b = List[Int]()              # destroys a list that never was
```

The program then stops with a segmentation fault or a bad free. It can also continue with damaged memory. The fault is present at each optimization level.

Fill a local variable, and move it after the loops:

```mojo
def __init__(out self, count: Int):
    var a = List[Int]()
    for i in range(count):
        for j in range(3):
            a.append(i * j)
    self.a = a^
    self.b = List[Int]()
```

These forms are safe:

- One loop with no loop inside it.
- A loop inside a loop that names only local variables.
- Loops after the last field has a value.

The file `docs/mojo-compiler-issue/repro_init.mojo` shows the fault. It prints `del` before `made`. The fault crashed the clothing suites and the village, and 16 constructors in the project had the pattern.

## A live comparison is deleted

By default, Mojo 1.3.0 generates code on all the threads of the machine. In that mode it can delete a comparison that the program needs. `mojo build` and `mojo run` both have the fault.

`fft2` in `extensions/water/field.mojo` starts with this check:

```mojo
if sign != 1.0 and sign != -1.0:
    raise Error("FFT sign must be +1 or -1")
```

In `tests/test_capi_water.mojo`, a build with two, three or four threads had only the first comparison in its machine code. Thus `fft2` refused `-1.0`, and the water did not draw. A build with one thread had both comparisons. A build with `-O0` was also correct. A smaller program does not show the fault, so there is no short reproducer.

One thread makes most builds slower. Seven examples took a median of 55% more time to compile with one thread than with the default. See [Benchmarks](Benchmarks#mojo-120-against-mojo-130).

The `Makefile`, `tools/tool.sh`, `examples/capi/build.sh` and hosted CI pass `--num-threads 1`. `mojo doc` does not accept the flag. Pass it yourself when you type a `mojo build` or `mojo run` command.
