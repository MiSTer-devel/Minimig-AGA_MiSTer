# Minimig-AGA_MiSTer

This is a port of the minimig core to the [MiSTer board](https://github.com/MiSTer-devel).

[Minimig](http://en.wikipedia.org/wiki/Minimig) (short for Mini Amiga) is an open source re-implementation of an Amiga using a field-programmable gate array (FPGA). Original Minimig author is Dennis van Weeren.

## Building

With Quartus Prime Standard 25.1 installed at
`/home/solskogen/altera_lite/25.1std`, run:

```sh
make
```

The resulting RBF is written to `output_files/Minimig.rbf`. To use another
Quartus installation, override `QUARTUS_ROOT` with the path to its `quartus`
directory:

```sh
make QUARTUS_ROOT=/path/to/quartus
```

Individual flows are available as `synth`, `fit`, `asm`, and `timing`; use
`make clean` to remove Quartus build products.

The standard build already uses all physical CPU cores (16 on the reference
machine). The individual flows and `fast` target accept a job override such as
`make fast JOBS=8`. Fast mode uses reduced synthesis and fitter effort; on the
reference machine it cuts a clean build from about 12 to 9 minutes, but it does
not meet setup timing for this design and must be used only for compile checks.

[Amiga](http://en.wikipedia.org/wiki/Amiga_500) was - in my opinion - an amazing personal computer, announced around 1984, which - at the time - far surpassed any other personal computer on the market, with advanced graphic & sound capabilities, not to mention its great OS with preemptive multitasking capabilities.

The Minimig-MiSTer variant in this repository has been upgraded with [AGA chipset](http://en.wikipedia.org/wiki/Amiga_Advanced_Graphics_Architecture) capabilites, which allows it to emulate the latest Amiga models ([Amiga 1200](http://en.wikipedia.org/wiki/Amiga_1200)) and (partially) [Amiga CD32](http://en.wikipedia.org/wiki/Amiga_CD32)). Of course it also supports previous OCS/ECS Amigas like [Amiga 500](http://en.wikipedia.org/wiki/Amiga_500), [Amiga 600](http://en.wikipedia.org/wiki/Amiga_600) etc.

This version has been modified to add support for MiSTer Floppy, SCP and IPF support - see https://mister.robsmithdev.co.uk

## Core features supported

* Chipset variants : OCS, ECS, AGA, CD32, CDTV
* ChipRAM : 0.5MB - 2.0MB
* SlowRAM : 0.0MB - 1.5MB
* FastRAM : 0.0MB - 384MB
* CPU core : 68000, 68010, 68EC020, 68EC030, 68030 (with MMU, no FPU)
* Kickstart : 1.2, 1.3, 2.0, 3.0, 3.1, 3.1.4, 3.2 (256kB, 512kB & 1MB kickstart ROMs currently supported)
* HRTmon with custom registers mirror
* Action Replay (AR5, DeMoN v2 layout): AR5.ROM in games/Amiga, Cartridge: Action Replay in the System menu (needs a Main with the cartridge choice)
* Floppy drives : 1-4 floppies (supports ADF floppy image format), with normal & turbo speeds
* Up to 4 IDE devices
* CDROM
* Video standard : PAL / NTSC
* Supports almost all OCS/ECS/AGA custom resolutions
* RTG with up to 1920x1080 and 1600x1200 resolutions
* Peripherals : USB keyboards, USB mice, USB gamepads
* Serial connection to Linux with ability to connect to Internet.
* Ethernet A2065.
* Shared folder for rapid file exchange between Linux and Amiga.
* MIDI: both MiSTer internal emulation and external through USER_IO port (MT32-pi and generic MIDI device)
* Akiko chunk to planar implementation
* Mouse with wheel.
* SCP and IPF files
* MiSTer Floppy Hardware

## Usage

### Presets

Supported presets for most common Amiga models. You need to place Kickstart ROMs into Games/Amiga folder:
* A500.rom (KS v1.3)
* A600.rom (KS v2.05)
* A1200.rom (KS v3.1)
* CD32.rom + CD32_ext.rom (KS v3.1) (see CD32 and CDTV section)
* CDTV.rom + CDTV.rom (KS v1.3) (see CD32 and CDTV section)

While Kickstart versions above are recommended as most used in corresponding configs, it's not limited to that.
For other more advanced configs and non-listed hardware, additional OSD options and configuration Load/Save are available.

### Screen adjustment
Adjustment is initiated from OSD menu. 
Keyboard control:
* Cursor keys - top/left corner.
* ALT+Cursor keys - bottom/right corner.
* Enter - finish and store position.
* Backspace - reset do default.
* Esc - cancel and finish.

Positions are saved in the configuration file. Up to 64 different resolutions can be adjusted.

### Shared folder

All required files (and sources) are in extra/MiSTer_share.lha

Amiga driver is based on Niklas Ekström [a314](https://github.com/niklasekstrom/a314) driver.

On Amiga:
- copy dummy.device to DEVS:
- copy MountList to DEVS: (or add content from MountList to existing file)
- copy MiSTerFileSystem to L:
- open CLI and type there: mount share:
- MiSTer drive will appear on main WB screen. If it will work, then you can add this command into user-startup file, and it will be mounted at every boot.

On Linux side the folder is "shared" inside Amiga folder.

### Ethernet (A2065)

The core emulates a Commodore A2065 Zorro II Ethernet card (AMD Am7990 LANCE). It appears to AmigaOS as a real A2065, so the standard `a2065.device` SANA-II driver is used. No MiSTer-specific Amiga software is needed.

The card is selected in the OSD under System → Ethernet. The setting is saved with the Minimig config. Modes not supported by the current hardware/kernel are skipped:
* OFF - card idle (it still appears in autoconfig, but no traffic is passed).
* eth0 - MiSTer's onboard NIC, shared with Linux. The Amiga gets its own MAC address on the LAN.
* eth1 - a dedicated second NIC (e.g. USB Ethernet adapter), used exclusively by the Amiga.
* macvlan - a virtual interface on top of eth0, so the Amiga has its own MAC/IP on the LAN without a second NIC.
* tap0 - a tap device on a private subnet. Routing/NAT on the Linux side must be set up by the user. Use this for Amiga↔MiSTer-only networking or for going out over WiFi (a WiFi station can't carry a second MAC address).

On Amiga:
- install a TCP/IP stack. Tested with [AmiNetXDuo](https://github.com/tinic/AmiNetXDuo) (free, MIT-licensed, IPv4+IPv6), Roadshow, MiamiDX and AmiTCP 3.3.
- copy a2065.device to DEVS:Networks (if it isn't there already). Tested with v2.16a from Aminet: [a2065v216a.lha](https://aminet.net/package/driver/net/a2065v216a).
- configure the interface with a2065.device, unit 0 and DHCP. For AmiNetXDuo or Roadshow (both use the same configuration files) create DEVS:NetInterfaces/A2065 containing:
```
device=a2065.device
unit=0
configure=dhcp
```
- open CLI and type there: AddNetInterface A2065
- if it works, then you can add this command into user-startup file.

Notes:
* The Amiga shows its station address as 00:80:10:00:00:00. This is cosmetic. On the wire, a unique address derived from the MiSTer NIC is used.
* Throughput is limited by the Amiga CPU rather than by the card (around 500KB/s with a 68020).

### RTG

* install [Picasso96.lha](http://aminet.net/package/driver/video/Picasso96) Choose uaegfx while installing.
* remove uaegfx (or whatever driver you choose in install) from SYS:Devs/Monitors
* extract [MiSTer_RTG.lha](https://github.com/MiSTer-devel/Minimig-AGA_MiSTer/raw/MiSTer/extra/rtg_driver/MiSTer_RTG.lha) and copy content to SYS:
* reboot

New video modes will appear in ScreenMode preference. For more screen modes use Picasso96Mode preference (attn: it has awkward interface!)

**Note: RTG outputs to HDMI primarily as it uses scaler.**
If you want to see RTG video on VGA output, then set vga_scaler=1 in MiSTer.ini.
RTG is available only for 68030 and 68EC030 CPU.

### 68EC020

The 68EC020 of the System page is the CPU of a stock A1200, cycle exact: AIBB and SysInfo give the speed of a real A1200 with no Fast RAM. With the AGA chipset it reads and writes chip RAM 32 bits at a time, as the A1200 does.

As on the real chip its address bus is 24 bits wide, so its Fast RAM stops at 8MB: 256MB and 384MB need the 68030 or the 68EC030.

### 68030

The 68030 of the System page has its MMU, which stays off until a program uses it, as on the real CPU (NetBSD 9.2 runs on it). There is no FPU.

68030 Fast runs at full speed. 68030 40MHz runs as fast as a real 68030 card at 40MHz, for the games that need the timing of a real machine: Stunt Car Racer, for one, shows graphic glitches with a faster CPU.

### 68EC030

The 68EC030 of the System page is the 68030 without its MMU, as on the real chip, for software that uses the 030 like a 020: SysInfo, XSysInfo and AIBB see no MMU, and MuForce refuses to start. It runs at 40MHz, 50MHz and Fast like the 68030.

### IDE and CDROM
By default up to 2 IDE devices are supported. For Secondary Master/Slave devices, you have to install either IDEFix97 (shareware, WB3.1/3.9) or AtapiMagic (freeware, WB 3.1.4/3.2).
Removable/CD mode allows to hot swap CDs. Currently audio portion of CD isn't implemented (although playback commands should be accepted).

### How to make a new HDF (HDD Image)
Only plain/raw HDF images are supported. WinUAE Dynamic HDF and Sparse File HDF formats are not supported.

1) Create an empty HDF file of required size on PC (ideally fill it by 0 if possible).
2) Copy it to MiSTer
3) Mount it as HDF on OSD, and also mount some adf with HDToolBox (for example install3.2.adf from OS3.2)
4) Boot that ADF
5) go to HDToolBox, then Change Drive Type -> Define New -> Read Configuration. Then Ok, Ok. Then Save Changes to Drive.
6) Press Partition Drive. Optionally delete MDH1 partition, expand MDH0 to full drive. Rename MDH0 to standard DH0 name, mark it as Bootable. Then OK, then Save Changes to Drive.
7) Exit, reboot.
8) After booting you will see DH0:Uninitialized. Format it from Workbench menu. You can use Quick format option.
9) Install required OS.

### CD32 and CDTV

For quick CD32 and CDTV game start from OSD menu you need to place following files into Games/Amiga folder:
* CD32: CD32.rom (Kickstart main ROM) and CD32_ext.rom (Extended CD32 ROM). Only one version set exists: KS 3.1 r40.060 + ExtROM r40.60
* CDTV: CDTV.rom (Kickstart main ROM) and CDTV_ext.rom (Extended CDTV ROM). Any version should work.

Instead of ROM+ExtROM, combined 1MB ROM is supported (*_ext.rom not required).
* CD32.rom: CD32_ext.rom+CD32.rom (1MB total)
* CDTV.rom: CDTV_ext.rom+CDTV_ext.rom+CDTV.rom[+CDTV.rom] (1MB total)

Besides original CD32 and CDTV use for games, these HW add-ons can be used in AmigaOS/Workbench as a CD drive, leaving all 4 IDE drives for HDD use.
Note1: enable either CD32 or CDTV, not both.
Note2: remove CD0(CD1-CD9) supporting files from devs:DOSDrivers as CD is fully handled by ExtROM.
You have to use appropriate ROM/ExtROM from CD32/CDTV to let AmigaOS recognize CD drive. Tested in AmigaOS v3.2.
CDTV mode is preferred because appropriate updated ROM and ExtROM v3.2 for CDTV are included in AmigaOS 3.2 installation CD.
Besides original CDTV HW config, you can use up to Amiga 1200 config (68030 + AGA + 2MB ChipRAM + 384MB FastRAM and A1200 KS ROM).
CD32 official KS 3.1 set of ROMs also work with AmigaOS 3.2 (remember to use IDEFix to access HDD >4GB).

### Floppy drive sounds

The Drive Sounds item of the Audio & Video page plays the sounds of the floppy drives (motor, head steps, disk insert and eject): Off, Quiet, Normal or Loud. It needs [drivesounds.bin](https://github.com/MiSTer-devel/Minimig-AGA_MiSTer/raw/MiSTer/releases/drivesounds.bin) in `games/Amiga` on the SD card; without it the item shows "No file". Only the emulated drives make sounds, not the real drives on the MiSTer floppy adapter. The samples are by Alastair M. Robinson, from [MinimigAGA-MiST-TC64](https://github.com/minimig-dev/MinimigAGA-MiST-TC64) (GPL v3).

### MIDI
Supported internal MiSTer emulation and external devices such as MT32-pi or generic MIDI though USER_IO.
For MIDI-IN support through USER_IO set UART mode to None in OSD settings.

### Akiko
Chunk to planar engine of Akiko is supported. It requires SetAkiko util (from releases/WheelDriverAkiko.adf) to be executed.

### Mouse Wheel
To enable wheel support both WheelDriver and FreeWheel must be run from releases/WheelDriverAkiko.adf

### Software
To use the core, you will need a Kickstart ROM image file, which you can obtain by copying Kickstart ROM IC from your actual Amiga, or by buying an [Amiga Forever](http://www.amigaforever.com/) software pack. The Kickstart image should be placed on the root of the SD card with the name KICK.ROM. Minimig also supports the [AROS](http://aros.sourceforge.net/) Kickstart ROM replacement.

The Minimig can read any ADF floppy images you place on the SD card. I recommend at least Workbench 1.3 or 3.1 (AmigaOS), some of the Amigas great games (I recommend Ruff'n'Tumble) or some of the amazing demos from the vast Amiga demoscene (like State of the Art from Spaceballs).

The Minimig can also use HDF harddisk images, which can be created with [WinUAE](http://www.winuae.net/).

### Recommended minimig config

* for ECS games / demos : CPU = 68000, Turbo=NONE, Chipset=ECS, ChipRAM=0.5MB, slowRAM=0.5MB, Kickstart 1.3
* for AGA games / demos : CPU = 68EC020, Turbo=NONE, Chipset=AGA, ChipRAM=2MB, SlowRAM=0MB, FastRAM=8MB, Kickstart 3.1

### Controlling minimig

Keyboard special keys:

* F12         - OSD menu
* F11         - start monitor (HRTmon) or freeze (Action Replay) if a cartridge is enabled in OSD menu (otherwise F11 is the Amiga HELP key)
* ScrollLock  - toggle keyoard only / mouse / joystick 1 / joystick 2 emulation on the keyboard (direction keys + LCTRL)


## Sources

This sourcecode is based on Rok Krajnc project ([minimig-de1](https://github.com/rkrajnc/minimig-de1)).

Original Minimig sources from Dennis van Weeren with updates by Jakub Bednarski are published on [Google Code](http://code.google.com/p/minimig/).

Some Minimig updates are published on the [Minimig Discussion Forum](http://www.minimig.net/), done by Sascha Boing.

ARM firmware updates and Minimig-tc64 port changes by Christian Vogelsang ([minimig_tc64](https://github.com/cnvogelg/minimig_tc64)) and A.M. Robinson ([minimig_tc64](https://github.com/robinsonb5/minimig_tc64)).

MiSTer project by Sorgelig ([MiSTer](https://github.com/MiSTer-devel)).

TG68K.C core by Tobias Gubener.


## Links & more info

My page [somuch.guru](http://somuch.guru/).

Further info about Minimig can be found on the [Minimig Discussion Forum](http://www.minimig.net/).

MiSTer board support & other cores on the [MiSTer Project Page](https://github.com/MiSTer-devel).


## License

Copyright © 2011 - 2016 Rok Krajnc (rok.krajnc@gmail.com)

Copyright © 2005 - 2015 Dennis van Weeren, Jakub Bednarski, Sascha Boing, A.M. Robinson, Tobias Gubener, Till Harbaum

Copyright © 2017 - 2020 Sorgelig (mister.devel@gmail.com)

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <http://www.gnu.org/licenses/>.
