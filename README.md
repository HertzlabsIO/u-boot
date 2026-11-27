# U-Boot and OpenSBI for the Hertzlabs mark1 (LampSystem)

LampSystem is the operating system of the Hertzlabs mark1 audio amplifier, which is built on the StarFive
JH7110 SoC (Milk-V Mars CM Lite). This repository holds the complete corresponding source of the
LampSystem U-Boot build: U-Boot proper plus OpenSBI, made from pinned upstream sources with our patch,
configuration fragments and built-in boot logic.

- U-Boot is licensed under GPL-2.0-or-later; see `Licenses/` in the U-Boot source archive.
- OpenSBI is licensed under BSD-2-Clause; see `COPYING.BSD` in its archive.

## Sources

| Component | Upstream | Tag | Commit | Archive (release asset) | sha256 |
|---|---|---|---|---|---|
| U-Boot | https://source.denx.de/u-boot/u-boot.git | v2026.10 (signed by Tom Rini) | `5508406582f6f7120dce0c4b3059819a41788db2` | `u-boot-v2026.10.tar.xz` | `c7379bd54b17c1999c1eaa9009786378f9a492862c6b9f012acadf663e8f3742` |
| OpenSBI | https://github.com/riscv-software-src/opensbi.git | v1.9 (signed by Anup Patel) | `cbf9f6734dd85a982c63e3cb5db7ffe09da839ca` | `opensbi-v1.9.tar.xz` | `745e6547632d3d2bbad026b8193f6162023e37dd8abcff84f978b8dee9c50727` |

The archives are `git archive` of these commits.

## Our changes and build inputs

| File | What it is |
|---|---|
| [patches/0001-lampsystem-lsyscpu.patch](patches/0001-lampsystem-lsyscpu.patch) | The `lsyscpu` command (CPU frequency at boot) and board hooks |
| [lamp-jh7110.config](lamp-jh7110.config) | Configuration fragment shared by all variants |
| [variant-dev.config](variant-dev.config), [variant-chain-dev.config](variant-chain-dev.config) | Per-variant fragments |
| [boot-v4.cmd](boot-v4.cmd) | Source of the built-in boot logic |
| [mkbootenv.sh](mkbootenv.sh) → [lsysboot-dev.env](lsysboot-dev.env) | Turns `boot-v4.cmd` into the built-in environment |
| [keys/pubkey-dev.dtb](keys/pubkey-dev.dtb) | Public key for FIT image verification, built into U-Boot's device tree. This is a public key only. |
| [u-boot-chain.its](u-boot-chain.its) | FIT description for the chain-loaded build |
| [commands-dev.txt](commands-dev.txt), [commands-chain-dev.txt](commands-chain-dev.txt) | Allowed command list (checked by our tests) |
| [mkuboot.sh](mkuboot.sh) | The build script, run on FreeBSD |

`mkuboot.sh` is copied from the LampSystem tree. There, `boot-v4.cmd` lives in `install/` and the key in
`keys/dev/`. To build from this repository, set `KEYDIR=keys` and adjust the `boot-v4.cmd` path. Build tools
are listed at the top of the script. The SPL in the board's SPI flash is the board vendor's; this build does
not produce or replace it.

## Releases

[RELEASES.md](RELEASES.md) lists each LampSystem release that contains this U-Boot, with the sources it was
built from.

## Source on request

For at least three years after Hertzlabs last ships a product that contains this software, anyone may ask for
its complete corresponding source code by writing to o.zhabotynskyi@hertzlabs.io. We supply it on a medium
customarily used for software interchange for no more than our cost of physically performing the distribution.
The same source is published here free of charge.
