; Threshold: pixel i becomes white (255) if it is 128 or brighter, else black (0).
; Threads in one warp take different sides of BRn, so this needs a program counter per thread.
MUL R0, %blockIdx, %blockDim   ; R0 = the first thread of my block
ADD R0, R0, %threadIdx         ; R0 = which pixel I am, i
LDR R1, R0                     ; R1 = pixel i
CONST R2, 128
CONST R3, 0                    ; the answer: black, unless the pixel is bright
CMP R1, R2
BRn DARK                       ; darker than 128? keep black
CONST R3, 255                  ; otherwise white
DARK: STR R0, R3               ; write the answer over pixel i
RET
