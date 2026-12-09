; P96 callback ABI and RTG blitter integration on the TG68K 68020.
        machine 68020
        include "hw.i"

        xref FillRect
        xref BlitRect
        xref BlitRectNoMaskComplete

VRAM    equ $02000000
REGS    equ $00B80100
DEF_FILL equ 386
DEF_COPY equ 402
DEF_ROP  equ 434

; Compare the original callback inputs with those received by a default.
CHECK_DEFAULT macro
        move.w  #1,$1900.w
        clr.w   $1902.w
        movem.l d0-d7/a0-a2,$1920.w
        jsr     \1
        cmpi.w  #\2,$1902.w
        bne.w   .fail20
        lea     $1920.w,a3
        lea     $1950.w,a4
        moveq   #10,d0
.\@:
        move.l  (a3)+,d1
        cmp.l   (a4)+,d1
        bne.w   .fail21
        dbra    d0,.\@
        clr.w   $1900.w
        endm

        dc.l    $00002000
        dc.l    start

start:
        lea     $2000.w,sp
        move.b  #3,CIAA_DDRA
        move.b  #2,CIAA_PRA
        clr.w   $1900.w

        moveq   #9,d0
        movec   d0,cacr

        lea     board_info(pc),a0
        lea     $1800.w,a1
        move.l  #VRAM,0(a1)
        move.w  #64,4(a1)
        move.l  #1,8(a1)

        ; 8-bit hardware fill.
        move.l  #VRAM+64,0(a1)
        move.w  #64,4(a1)
        move.l  #0,8(a1)
        moveq   #1,d0
        moveq   #2,d1
        moveq   #17,d2
        moveq   #3,d3
        move.l  #$5a,d4
        move.b  #$ff,d5
        moveq   #1,d7
        jsr     FillRect
        cmpi.b  #$5a,(VRAM+64+2*64+1).l
        bne.w   .fail2

        ; Masked chunky fill falls back to the software callback.
        move.b  #$a5,(VRAM+8192).l
        move.l  #VRAM+8192,0(a1)
        moveq   #0,d0
        moveq   #0,d1
        moveq   #1,d2
        moveq   #1,d3
        move.l  #$5a,d4
        move.b  #$0f,d5
        moveq   #1,d7
        jsr     FillRect
        moveq   #0,d6
        move.b  (VRAM+8192).l,d6
        cmpi.b  #$aa,d6
        bne.w   .fail13

        ; 16-bit hardware fill and copy.
        move.l  #VRAM+1024,0(a1)
        move.w  #64,4(a1)
        move.l  #4,8(a1)
        moveq   #1,d0
        moveq   #0,d1
        moveq   #19,d2
        moveq   #2,d3
        move.l  #$1234,d4
        move.b  #$ff,d5
        moveq   #4,d7
        jsr     FillRect
        moveq   #1,d0
        moveq   #0,d1
        moveq   #22,d2
        moveq   #1,d3
        moveq   #19,d4
        moveq   #2,d5
        move.b  #$ff,d6
        moveq   #4,d7
        jsr     BlitRect
        cmpi.w  #$1234,(VRAM+1024+64+22*2).l
        bne.w   .fail5

        ; 24-bit fill uses the P96 default; copy uses the hardware.
        move.l  #VRAM+4096,0(a1)
        move.w  #96,4(a1)
        move.l  #3,8(a1)
        moveq   #1,d0
        moveq   #1,d1
        moveq   #17,d2
        moveq   #3,d3
        move.l  #$123456,d4
        move.b  #$ff,d5
        moveq   #3,d7
        jsr     FillRect
        lea     VRAM+4096+96+3,a0
        cmpi.b  #$56,(a0)+
        bne.w   .fail7
        cmpi.b  #$34,(a0)+
        bne.w   .fail7
        cmpi.b  #$12,(a0)+
        bne.w   .fail7
        moveq   #1,d0
        moveq   #1,d1
        moveq   #20,d2
        moveq   #2,d3
        moveq   #9,d4
        moveq   #3,d5
        move.b  #$ff,d6
        moveq   #3,d7
        lea     board_info(pc),a0
        lea     $1800.w,a1
        jsr     BlitRect
        cmpi.b  #$12,(VRAM+4096+2*96+20*3+2).l
        bne.w   .fail14
        moveq   #1,d0
        moveq   #1,d1
        moveq   #2,d2
        moveq   #1,d3
        moveq   #9,d4
        moveq   #3,d5
        move.b  #$ff,d6
        moveq   #3,d7
        jsr     BlitRect
        cmpi.b  #$12,(VRAM+4096+3*96+10*3+2).l
        bne.w   .fail15

        ; An overlapping hardware copy must preserve the original source bytes.
        lea     board_info(pc),a0
        lea     $1800.w,a1
        move.l  #VRAM+12288,(a1)
        move.w  #64,4(a1)
        move.l  #$01020304,(VRAM+12288).l
        move.l  #$05060708,(VRAM+12292).l
        moveq   #0,d0
        moveq   #0,d1
        moveq   #2,d2
        moveq   #0,d3
        moveq   #6,d4
        moveq   #1,d5
        moveq   #-1,d6
        moveq   #1,d7
        jsr     BlitRect
        cmpi.l  #$01020102,(VRAM+12288).l
        bne.w   .fail22
        cmpi.l  #$03040506,(VRAM+12292).l
        bne.w   .fail22

        ; 32-bit hardware fill and SRC minterm copy.
        move.l  #VRAM+16384,0(a1)
        move.w  #128,4(a1)
        move.l  #8,8(a1)
        moveq   #0,d0
        moveq   #0,d1
        moveq   #13,d2
        moveq   #2,d3
        move.l  #$12345678,d4
        move.b  #$ff,d5
        moveq   #8,d7
        jsr     FillRect
        moveq   #0,d0
        moveq   #0,d1
        moveq   #20,d2
        moveq   #1,d3
        moveq   #13,d4
        moveq   #2,d5
        move.b  #12,d6
        moveq   #8,d7
        move.l  a1,a2
        lea     board_info(pc),a0
        jsr     BlitRectNoMaskComplete
        cmpi.l  #$12345678,(VRAM+16384+128+20*4).l
        bne.w   .fail11
        move.l  #0,(VRAM+16384+128+30*4).l
        moveq   #0,d0
        moveq   #0,d1
        moveq   #30,d2
        moveq   #1,d3
        moveq   #1,d4
        moveq   #1,d5
        move.b  #14,d6              ; S OR D
        moveq   #8,d7
        jsr     BlitRectNoMaskComplete
        cmpi.l  #$12345678,(VRAM+16384+128+30*4).l
        bne.w   .fail19

        ; Masked fill is rejected before the hardware geometry checks.
        lea     board_info(pc),a0
        lea     $1800.w,a1
        lea     $1820.w,a2
        moveq   #2,d0
        moveq   #3,d1
        moveq   #4,d2
        moveq   #5,d3
        move.l  #$12345678,d4
        moveq   #15,d5
        moveq   #42,d6
        moveq   #1,d7
        CHECK_DEFAULT FillRect,1

        ; Fill rejected after the driver has modified its argument registers.
        lea     board_info(pc),a0
        lea     $1800.w,a1
        move.l  #VRAM+$7ffff0,(a1)
        move.w  #64,4(a1)
        moveq   #8,d0
        moveq   #1,d1
        moveq   #12,d2
        moveq   #2,d3
        move.l  #$12345678,d4
        moveq   #-1,d5
        moveq   #42,d6
        moveq   #4,d7
        lea     $1820.w,a2
        CHECK_DEFAULT FillRect,1

        ; Masked copy is rejected before entering the common path.
        lea     board_info(pc),a0
        lea     $1800.w,a1
        lea     $1820.w,a2
        moveq   #2,d0
        moveq   #3,d1
        moveq   #4,d2
        moveq   #5,d3
        moveq   #6,d4
        moveq   #7,d5
        moveq   #15,d6
        moveq   #1,d7
        CHECK_DEFAULT BlitRect,2

        ; Copy rejected after the common path has calculated its addresses.
        lea     board_info(pc),a0
        lea     $1800.w,a1
        lea     $1820.w,a2
        move.l  #VRAM+$7ffff0,(a1)
        move.w  #64,4(a1)
        moveq   #1,d0
        moveq   #0,d1
        moveq   #8,d2
        moveq   #0,d3
        moveq   #12,d4
        moveq   #2,d5
        moveq   #-1,d6
        moveq   #4,d7
        CHECK_DEFAULT BlitRect,2

        ; SRC copy rejected late by the destination range check.
        lea     board_info(pc),a0
        lea     $1800.w,a1
        lea     $1820.w,a2
        move.l  #VRAM+1024,(a1)
        move.w  #64,4(a1)
        move.l  #VRAM+$7ffff0,(a2)
        move.w  #64,4(a2)
        moveq   #1,d0
        moveq   #0,d1
        moveq   #8,d2
        moveq   #0,d3
        moveq   #12,d4
        moveq   #2,d5
        moveq   #12,d6
        moveq   #4,d7
        CHECK_DEFAULT BlitRectNoMaskComplete,3

        ; Non-SRC minterm is rejected before the common path.
        lea     board_info(pc),a0
        lea     $1800.w,a1
        lea     $1820.w,a2
        moveq   #2,d0
        moveq   #3,d1
        moveq   #4,d2
        moveq   #5,d3
        moveq   #6,d4
        moveq   #7,d5
        moveq   #14,d6
        moveq   #8,d7
        CHECK_DEFAULT BlitRectNoMaskComplete,3

        TPASS 0

.fail2: TFAIL 2
.fail5: TFAIL 5
.fail7: TFAIL 7
.fail11:TFAIL 11
.fail13:TFAIL 13
.fail14:TFAIL 14
.fail15:TFAIL 15
.fail19:TFAIL 19
.fail20:TFAIL 20
.fail21:TFAIL 21
.fail22:TFAIL 22

board_info:
        dc.l    REGS
        dc.l    VRAM
        dcb.b   DEF_FILL-8,0
        dc.l    default_fill
        dcb.b   DEF_COPY-DEF_FILL-4,0
        dc.l    default_copy
        dcb.b   DEF_ROP-DEF_COPY-4,0
        dc.l    default_rop

; Test stand-ins for P96's pre-existing default callbacks.
default_fill:
        tst.w   $1900.w
        beq.b   .fill_real
        movem.l d0-d7/a0-a2,$1950.w
        move.w  #1,$1902.w
        rts
.fill_real:
        movem.l d2-d7/a2-a3,-(sp)
        move.l  d4,d6
        moveq   #1,d4
        cmpi.l  #3,d7
        bne.b   .fill_bpp
        moveq   #3,d4
.fill_bpp:
        movea.l (a1),a2
        and.l   #$ffff,d1
        mulu.w  4(a1),d1
        adda.l  d1,a2
        and.l   #$ffff,d0
        mulu.w  d4,d0
        adda.l  d0,a2
        and.l   #$ffff,d2
        and.l   #$ffff,d3
.fill_row:
        move.l  d2,d0
        movea.l a2,a3
.fill_pixel:
        move.l  d4,d7
        cmpi.l  #1,d7
        bne.b   .fill_colour
        move.b  (a3),d1
        eor.b   d6,d1
        and.b   d5,d1
        eor.b   d1,(a3)+
        bra.b   .fill_next
.fill_colour:
        move.l  d6,d1
.fill_bytes:
        move.b  d1,(a3)+
        lsr.l   #8,d1
        subq.l  #1,d7
        bne.b   .fill_bytes
.fill_next:
        subq.l  #1,d0
        bne.b   .fill_pixel
        add.w   4(a1),a2
        subq.l  #1,d3
        bne.b   .fill_row
        movem.l (sp)+,d2-d7/a2-a3
        rts

default_copy:
        tst.w   $1900.w
        beq.b   .copy_real
        movem.l d0-d7/a0-a2,$1950.w
        move.w  #2,$1902.w
        rts
.copy_real:
        movem.l d2-d7/a2-a4,-(sp)
        moveq   #3,d6
        movea.l (a1),a2
        movea.l (a1),a3
        and.l   #$ffff,d1
        mulu.w  4(a1),d1
        adda.l  d1,a2
        and.l   #$ffff,d3
        mulu.w  4(a1),d3
        adda.l  d3,a3
        and.l   #$ffff,d0
        mulu.w  d6,d0
        adda.l  d0,a2
        and.l   #$ffff,d2
        mulu.w  d6,d2
        adda.l  d2,a3
        and.l   #$ffff,d4
        mulu.w  d6,d4
        adda.l  d4,a2
        adda.l  d4,a3
        and.l   #$ffff,d5
.copy_row:
        move.l  d4,d0
.copy_byte:
        move.b  -(a2),-(a3)
        subq.l  #1,d0
        bne.b   .copy_byte
        add.w   4(a1),a2
        add.w   4(a1),a3
        adda.l  d4,a2
        adda.l  d4,a3
        subq.l  #1,d5
        bne.b   .copy_row
        movem.l (sp)+,d2-d7/a2-a4
        rts

; The expanded test exercises the only unsupported ROP as a 32-bit OR.
default_rop:
        tst.w   $1900.w
        beq.b   .rop_real
        movem.l d0-d7/a0-a2,$1950.w
        move.w  #3,$1902.w
        rts
.rop_real:
        move.l  a3,-(sp)
        movea.l (a1),a0
        movea.l (a2),a3
        and.l   #$ffff,d1
        mulu.w  4(a1),d1
        adda.l  d1,a0
        and.l   #$ffff,d3
        mulu.w  4(a2),d3
        adda.l  d3,a3
        and.l   #$ffff,d0
        lsl.l   #2,d0
        adda.l  d0,a0
        and.l   #$ffff,d2
        lsl.l   #2,d2
        adda.l  d2,a3
        move.l  (a3),d0
        or.l    (a0),d0
        move.l  d0,(a3)
        move.l  (sp)+,a3
        rts

        end
