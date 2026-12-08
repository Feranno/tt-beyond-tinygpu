## How it works

A small GPU: one core with two warps of four threads. Each thread has its own 16 registers,
load/store unit and program counter; the two warps share the core's four ALUs, one warp per clock.
A 32-line instruction cache sits in front of program memory, and each warp fetches its next
instruction while the current one runs. Threads that take different sides of a branch run one
side at a time and meet again afterwards. It runs programs written for [beyond-tinygpu](https://github.com/Feranno/beyond-tinygpu)'s
16-bit instruction set (ADD, SUB, MUL, DIV, CMP, BRnzp, LDR, STR, CONST, RET).

A chip this size has no room for memory, so the host keeps it: a 256 x 16-bit program memory and a
256 x 8-bit data memory. When the GPU needs an instruction, a load or a store, it raises REQ and puts
the address on the outputs; the host answers one byte at a time and pulses STROBE after each byte.

| Request | IS_PROG | IS_WRITE | Bytes |
|---|---|---|---|
| Instruction fetch | 1 | 0 | host gives low byte, STROBE; then high byte, STROBE |
| Load | 0 | 0 | host gives the byte, STROBE |
| Store | 0 | 1 | host reads the address, STROBE; reads the data byte, STROBE |

SECOND (uio[7]) is 1 while the second byte of a request is expected. The host's pins pass through
two-flip-flop synchronizers, so the host can run on its own clock; hold each pin at least 3 clocks.

## How to test

1. Reset (rst_n low, then high).
2. Put the thread count on ui_in and pulse DCR_WE (uio[4..6] start at 0).
3. Set START to 1.
4. Answer requests until DONE goes high.

`test/test.py` does exactly this with matadd (C = A + B for 8 numbers, 8 threads in 2 blocks of 4).
Afterwards C sits at data addresses 16 to 23 in the host's memory.

## External hardware

None. The demo board's microcontroller plays the host.
