"""A tiny assembler for beyond-tinygpu.       Reading guide: docs/modules/assembler.md

Turns text like

    loop:
        ADD R2, R2, R1      ; comments start with ; or #
        CMP R3, R5
        BRn loop
        RET

into 16-bit instructions. Usage:

    python3 asm/assembler.py kernels/matadd.asm      # prints one hex word per line

or from Python: `from assembler import assemble; words = assemble(text)`.
"""
import re
import sys

OPCODES = {"NOP": 0x0, "BR": 0x1, "CMP": 0x2, "ADD": 0x3, "SUB": 0x4, "MUL": 0x5,
           "DIV": 0x6, "LDR": 0x7, "STR": 0x8, "CONST": 0x9, "RET": 0xF}

# The read-only special registers can be written by name.
ALIASES = {"%blockidx": 13, "%blockdim": 14, "%threadidx": 15}

# Which fields each instruction takes, in the order you write them.
#   rd/rs/rt are registers; imm is an 8-bit number; target is a label or number.
FORMATS = {
    "NOP": [], "RET": [],
    "ADD": ["rd", "rs", "rt"], "SUB": ["rd", "rs", "rt"],
    "MUL": ["rd", "rs", "rt"], "DIV": ["rd", "rs", "rt"],
    "LDR": ["rd", "rs"],       # rd = mem[rs]
    "STR": ["rs", "rt"],       # mem[rs] = rt
    "CMP": ["rs", "rt"],
    "CONST": ["rd", "imm"],
    "BR": ["target"],
}


class AsmError(Exception):
    pass


def parse_register(tok, line_no):
    t = tok.lower()
    if t in ALIASES:
        return ALIASES[t]
    m = re.fullmatch(r"r(\d+)", t)
    if not m or int(m.group(1)) > 15:
        raise AsmError(f"line {line_no}: '{tok}' is not a register (R0..R15 or %blockIdx, %blockDim, %threadIdx)")
    return int(m.group(1))


def parse_number(tok, line_no):
    try:
        value = int(tok, 0)
    except ValueError:
        raise AsmError(f"line {line_no}: '{tok}' is not a number") from None
    if not 0 <= value <= 255:
        raise AsmError(f"line {line_no}: {value} doesn't fit in 8 bits (0..255)")
    return value


def assemble(text):
    # Pass 1: find labels, so a branch can jump forward to a label defined later.
    labels, lines = {}, []
    for line_no, raw in enumerate(text.splitlines(), 1):
        line = re.split(r"[;#]", raw, maxsplit=1)[0].strip()
        while ":" in line:
            label, line = line.split(":", 1)
            labels[label.strip()] = len(lines)
            line = line.strip()
        if line:
            lines.append((line_no, line))

    # Pass 2: encode each instruction.
    words = []
    for line_no, line in lines:
        mnemonic, _, rest = line.partition(" ")
        args = [a.strip() for a in rest.split(",") if a.strip()]
        upper = mnemonic.upper()
        nzp = 0
        if upper.startswith("BR"):
            flags = upper[2:] or "NZP"
            if not set(flags) <= set("NZP"):
                raise AsmError(f"line {line_no}: '{mnemonic}': branch flags must be n, z, p")
            nzp = (("N" in flags) << 2) | (("Z" in flags) << 1) | ("P" in flags)
            upper = "BR"
        if upper not in FORMATS:
            raise AsmError(f"line {line_no}: unknown instruction '{mnemonic}'")
        fmt = FORMATS[upper]
        if len(args) != len(fmt):
            raise AsmError(f"line {line_no}: {upper} takes {len(fmt)} operand(s), got {len(args)}")

        rd = rs = rt = 0
        low8 = None
        for kind, tok in zip(fmt, args):
            if kind == "rd":
                rd = parse_register(tok, line_no)
            elif kind == "rs":
                rs = parse_register(tok, line_no)
            elif kind == "rt":
                rt = parse_register(tok, line_no)
            elif kind == "imm":
                low8 = parse_number(tok, line_no)
            elif kind == "target":
                low8 = labels[tok] if tok in labels else parse_number(tok, line_no)

        word = OPCODES[upper] << 12
        if upper == "BR":
            word |= (nzp << 9) | low8
        elif low8 is not None:
            word |= (rd << 8) | low8
        else:
            word |= (rd << 8) | (rs << 4) | rt
        words.append(word)
    if len(words) > 256:
        raise AsmError(f"program has {len(words)} instructions; program memory holds 256")
    return words


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: python3 asm/assembler.py FILE.asm")
    with open(sys.argv[1]) as f:
        for i, w in enumerate(assemble(f.read())):
            print(f"{i:3d}: {w:04x}")
