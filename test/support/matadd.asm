; Vector add: C[i] = A[i] + B[i] for 8 elements.
; Data memory: A at 0..7, B at 8..15, C at 16..23.
; Launch with 8 threads: 2 blocks of 4, one per core.

    MUL   R0, %blockIdx, %blockDim   ; i = blockIdx * blockDim
    ADD   R0, R0, %threadIdx         ;   + threadIdx

    CONST R1, 0                      ; base address of A
    CONST R2, 8                      ; base address of B
    CONST R3, 16                     ; base address of C

    ADD   R4, R1, R0                 ; address of A[i]
    LDR   R4, R4                     ; R4 = A[i]
    ADD   R5, R2, R0                 ; address of B[i]
    LDR   R5, R5                     ; R5 = B[i]
    ADD   R6, R4, R5                 ; R6 = A[i] + B[i]
    ADD   R7, R3, R0                 ; address of C[i]
    STR   R7, R6                     ; C[i] = R6
    RET
