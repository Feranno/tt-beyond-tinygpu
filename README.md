# beyond-tinygpu on Tiny Tapeout

This branch turns [beyond-tinygpu](https://github.com/Feranno/beyond-tinygpu) into a chip design for
[Tiny Tapeout](https://tinytapeout.com), a shared run on SkyWater's 130 nm process. Every push builds
the layout (a `.gds` file) in GitHub Actions; nothing to install.

It's step 17 of the sandbox: the lessons are in `sandbox/guide/tapeout-*.md` on `main`.

## What's here

- `src/sv/`: the GPU, copied from the sandbox's worked answers on `main`: the modules from steps 1 to 16
  (`sandbox/solutions/alu.sv` to `warps.sv`), `gpu_chip.sv` from `sandbox/tests/bench/`, and the step 17
  wrapper `tt_um_feranno_beyond_tinygpu.sv` that fits it to Tiny Tapeout's 24 pins. One core, two warps of
  4 threads, a 32-line instruction cache, a PC per thread, fetch overlapped with execution. The host keeps
  the memory; see `docs/info.md`.
- `src/sv2v.sh`: turns the SystemVerilog into `src/project.v`, which the chip tools read.
- `info.yaml`: title, size (8x2 tiles) and pin names.
- `test/`: cocotb tests that play the host and run matadd and a diverging threshold kernel through the pins.

## Run the tests

```sh
pip install -r test/requirements.txt    # cocotb; also needs iverilog
make -C test
```

## The chip build

The **gds** workflow runs sv2v, then LibreLane (synthesis, placement, clock tree, routing, checks)
and Tiny Tapeout's precheck. Open the run's summary for the cell count and how full the tiles are;
download the `tt_submission` artifact for the `.gds`.

## Submitting

Tiny Tapeout takes a whole repository. To submit: make a new repository from this branch
(`git push <new-repo> tinytapeout:main`), then enter it at [app.tinytapeout.com](https://app.tinytapeout.com).
Tiles cost money on each shuttle; check the current price there.
