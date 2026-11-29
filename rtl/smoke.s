.data
    byte result[2]
.dataend
.code
    ldi rtmp, result
    ldi rres, 39
    ldi rarg2, 42
loop:
    inc rres
    j rres, rarg2, lt, loop
    stbd [rtmp, 1], rres
    call read_result
    mov rarg1, rres
    syscall 2
    halt
read_result:
    push rzero
    ldbu rres, [rtmp, 1]
    leave
.codeend
