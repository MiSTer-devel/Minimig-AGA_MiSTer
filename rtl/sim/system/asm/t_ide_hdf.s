; Exercise the simulated HPS IDE host against an RDB image.
        include "hw.i"
IDE_DATA equ $da2000
IDE_COUNT equ $da2008
IDE_SECTOR equ $da200c
IDE_CYLLO equ $da2010
IDE_CYLHI equ $da2014
IDE_DEV equ $da2018
IDE_STATUS equ $da201c

        ROMHEADER start
start:
        move.b  #3,CIAA_DDRA
        move.b  #2,CIAA_PRA
        lea     $2000.w,sp
        move.b  #$a0,IDE_DEV
        move.b  #$ec,IDE_STATUS
        bsr     wait_drq
        move.w  IDE_DATA,d0
        cmpi.w  #$4000,d0
        bne     fail1
        move.w  #254,d1
.id:    move.w  IDE_DATA,d0
        dbra    d1,.id

        move.b  #$e0,IDE_DEV
        move.b  #1,IDE_COUNT
        move.b  #0,IDE_SECTOR
        move.b  #0,IDE_CYLLO
        move.b  #0,IDE_CYLHI
        move.b  #$20,IDE_STATUS
        bsr     wait_drq
        move.w  IDE_DATA,d0
        cmpi.w  #$5244,d0
        bne     fail2
        move.w  IDE_DATA,d0
        cmpi.w  #$534b,d0
        bne     fail3
        move.w  #253,d1
.drain: move.w  IDE_DATA,d0
        dbra    d1,.drain

        move.b  #1,IDE_COUNT
        move.b  #0,IDE_SECTOR
        move.b  #0,IDE_CYLLO
        move.b  #0,IDE_CYLHI
        move.b  #$30,IDE_STATUS
        bsr     wait_drq
        move.w  #255,d1
.write: move.w  #$a55a,IDE_DATA
        dbra    d1,.write
.busy:  btst    #7,IDE_STATUS
        bne.s   .busy
        move.b  #1,IDE_COUNT
        move.b  #0,IDE_SECTOR
        move.b  #0,IDE_CYLLO
        move.b  #0,IDE_CYLHI
        move.b  #$20,IDE_STATUS
        bsr     wait_drq
        move.w  IDE_DATA,d0
        cmpi.w  #$a55a,d0
        bne     fail5
        move.w  #254,d1
.drain_written:
        move.w  IDE_DATA,d0
        dbra    d1,.drain_written

        move.b  #1,IDE_COUNT
        move.b  #1,IDE_SECTOR
        move.b  #0,IDE_CYLLO
        move.b  #0,IDE_CYLHI
        move.b  #$30,IDE_STATUS
        bsr     wait_drq
        move.w  #255,d1
.write_second:
        move.w  #$5aa5,IDE_DATA
        dbra    d1,.write_second
.busy_second:
        btst    #7,IDE_STATUS
        bne.s   .busy_second

        move.b  #2,IDE_COUNT
        move.b  #$c6,IDE_STATUS
.busy_multiple:
        btst    #7,IDE_STATUS
        bne.s   .busy_multiple
        move.b  #2,IDE_COUNT
        move.b  #0,IDE_SECTOR
        move.b  #0,IDE_CYLLO
        move.b  #0,IDE_CYLHI
        move.b  #$c4,IDE_STATUS
        bsr     wait_drq
        move.w  IDE_DATA,d0
        cmpi.w  #$a55a,d0
        bne     fail6
        move.w  #254,d1
.drain_multiple:
        move.w  IDE_DATA,d0
        dbra    d1,.drain_multiple
        move.w  IDE_DATA,d0
        cmpi.w  #$5aa5,d0
        bne     fail7
        TPASS   0

wait_drq:
        move.l  #$100000,d2
.wait:  btst    #3,IDE_STATUS
        bne.s   .ready
        subq.l  #1,d2
        bne.s   .wait
        TFAIL   4
.ready: rts
fail1:  TFAIL   1
fail2:  TFAIL   2
fail3:  TFAIL   3
fail5:  TFAIL   5
fail6:  TFAIL   6
fail7:  TFAIL   7
