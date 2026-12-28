# Mojo compiler faults

Mojo 1.3.0 has two faults that build a wrong program with no error. Its runtime also replaces parts of the system zlib. The project works around all three. Build with `--num-threads 1`, give every field a value before a loop inside a loop names `self`, and open zlib with `open_zlib`.

## Affects

| Fault | Report | Toolchain | Workaround |
|---|---|---|---|
| A field with no value is destroyed in `__init__` | [modular/modular#8149](https://github.com/modular/modular/issues/8149) | 1.3.0 (`421b1046`), Linux, x86-64 | Fill local variables. Then move them into the fields. |
| A live comparison is deleted | [modular/modular#8150](https://github.com/modular/modular/issues/8150) | 1.3.0 (`421b1046`), Linux, x86-64 | `--num-threads 1` |
| The system zlib calls the zlib of Mojo | Not reported | 1.3.0 (`421b1046`), Linux, x86-64 | `open_zlib` in `tools/_zlib.mojo` |

Mojo 1.2.0 does not have the first fault or the third. No fault is checked on macOS. Check all three again when the pin moves, and read the reports first.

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

### `mojo run` applies the flag to the program

`mojo run --num-threads 1` also gives the program one thread. `parallelism_level()` then returns 1, and a render with ten workers takes as long as a render with one. The output is correct, but the program is slower. Mojo 1.2.0 does the same with the flag.

To time a program, or to use every core, build it and run the binary:

```bash
.venv/bin/mojo build --num-threads 1 -I . -o /tmp/cubes examples/cubes.mojo
/tmp/cubes out/cubes.png
```

`make bench`, `make bench-scene` and `make bench-examples` build first for this reason.

## The system zlib calls the zlib of Mojo

Mojo 1.3.0 loads `libLLVMSupport.so` into each program. That library exports a full copy of zlib. Mojo 1.2.0 has no such library.

A shared library can call its own functions through the symbol table of the process. The first library with the name then answers. So `deflateInit2_` in the system zlib can call `deflateReset` in `libLLVMSupport.so`. That copy does not know the stream, and the call returns -2.

The result depends on how the system zlib is linked. The zlib of Ubuntu 24.04 binds its own names, so it is safe. In the Debian 12 image of the coverage jobs, two suites failed with -2.

Open a C library that shares names with `libLLVMSupport.so` with `open_isolated`. It uses `RTLD_DEEPBIND`, so the library uses its own names first. For zlib, use `open_zlib`. `tests/test_zlib_tool.mojo` builds a small library that shows the fault.
