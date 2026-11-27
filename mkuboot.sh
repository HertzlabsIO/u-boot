#!/bin/sh
# LampSystem: own U-Boot proper (+ OpenSBI) for JH7110 / Mars CM Lite, built from
# upstream sources on the FreeBSD build VM. Epic "own bootloader"
# (_bmad-output/initiative-lampsystem/tickets/epic-bootloader/architecture-bootloader.md).
#
# usage: mkuboot.sh <variant>
#   variant: chain-dev  - RAM-only experiment build (variant-chain-dev.config): prompt
#                         "lamp-dev # ", no MMC write, no SPI flash, no env storage;
#                         output u-boot-chain.itb for tftpboot/loady + bootm from the
#                         stock U-Boot. Nothing is written to the board by this script.
#            dev        - the stand (variant-dev.config): boot logic built in
#                         (bootcmd from install/boot-v4.cmd via mkbootenv.sh, AD-88),
#                         prompt after a key within 1 s, watchdog from the start; also
#                         u-boot-chain.itb (for chain-loading, stage E3).
#
# Both: commands-<variant>.txt is the exact list of commands the binary may have
# (AD-89 white list; lampslot tests/boot_cmd.rs checks the built-in script against
# it); /chosen/lampsystem,uboot = "<version> <build id>", build id = sha256 of the
# patches, fragments, FIT public key and built-in env (BUILDINFO).
#
# Needs (pkg): riscv64-none-elf-gcc riscv64-none-elf-binutils gmake bison flex swig perl5
#              python3 py312-setuptools py312-pyelftools gnupg bash dtc gnutls git
# Sources are fetched once into $B/src and checked: signed tag (pinned key fingerprints)
# and pinned commit. The SPL built here is NOT used (the SPL in the SPI flash stays).
set -eu
(set -o pipefail) 2>/dev/null && set -o pipefail

VARIANT=${1:?usage: mkuboot.sh chain-dev|dev}
HERE=$(cd "$(dirname "$0")" && pwd)
LS=$(cd "$HERE/../.." && pwd)                 # lampsystem/
B=${B:-/build/boot}
KEYDIR=${KEYDIR:-$LS/keys/dev}                 # public half only: pubkey-dev.dtb
JOBS=${JOBS:-8}

UBOOT_TAG=v2026.10
UBOOT_COMMIT=5508406582f6f7120dce0c4b3059819a41788db2
UBOOT_URL=https://source.denx.de/u-boot/u-boot.git
UBOOT_SIGNER=F3CEA8743D60E0192F9B4C7A2BE2A0F50ABFE40A   # Tom Rini (keys.openpgp.org)
OPENSBI_TAG=v1.9
OPENSBI_COMMIT=cbf9f6734dd85a982c63e3cb5db7ffe09da839ca
OPENSBI_URL=https://github.com/riscv-software-src/opensbi.git
OPENSBI_SIGNER=65D9FBE6CE5EE8B1C343E7FFAD48EC55A2C72C07  # Anup Patel (keys.openpgp.org)

die() { echo "mkuboot: $*" >&2; exit 1; }
case $VARIANT in chain-dev|dev) ;; *) die "unknown variant $VARIANT" ;; esac
export PATH=/usr/local/bin:$PATH
export GNUPGHOME=$B/gnupg
CROSS=riscv64-none-elf-
command -v ${CROSS}gcc >/dev/null || die "no ${CROSS}gcc (pkg install riscv64-none-elf-gcc)"
mkdir -p "$B/src" "$B/out" "$B/dl" "$B/bin"
# U-Boot turns the built-in env text into a C array with `xxd -i` (stdin -> "0x.., ");
# FreeBSD has no xxd outside vim: the same with od(1)
if ! command -v xxd >/dev/null; then
    printf '%s\n' '#!/bin/sh' '# mkuboot.sh: xxd -i from stdin only' \
        '[ "$*" = "-i -" ] || [ "$*" = "-i" ] || { echo "xxd shim: only -i from stdin" >&2; exit 2; }' \
        'od -An -v -tx1 | awk '"'"'{ for (i = 1; i <= NF; i++) printf "0x%s, ", $i; print "" }'"'" > "$B/bin/xxd"
    chmod 755 "$B/bin/xxd"
    export PATH=$B/bin:$PATH
fi
[ -d "$GNUPGHOME" ] || { mkdir -p "$GNUPGHOME"; chmod 700 "$GNUPGHOME"; }

# fetch <url> <tag> <commit> <signer-fpr> <dir>
fetch_src() {
    if [ ! -d "$5" ]; then
        git clone -q --depth 1 --branch "$2" "$1" "$5"
    fi
    if ! gpg --batch --list-keys "$4" >/dev/null 2>&1; then
        fetch -q -o "$B/dl/$4.asc" "https://keys.openpgp.org/vks/v1/by-fingerprint/$4"
        gpg --batch --import "$B/dl/$4.asc"
    fi
    # the tag must be signed by exactly this key, and point at the pinned commit
    # (the pinned commit is the real anchor; the signature ties the pin to the maintainer)
    git -C "$5" verify-tag --raw "$2" > "$B/dl/verify-$2.txt" 2>&1 || die "$5: tag $2: bad signature"
    grep -q "^\[GNUPG:\] VALIDSIG $4 " "$B/dl/verify-$2.txt" || die "$5: tag $2 not signed by $4"
    [ "$(git -C "$5" rev-parse "$2^{commit}")" = "$3" ] || die "$5: $2 is not $3"
}
fetch_src $UBOOT_URL $UBOOT_TAG $UBOOT_COMMIT $UBOOT_SIGNER "$B/src/u-boot-$UBOOT_TAG"
fetch_src $OPENSBI_URL $OPENSBI_TAG $OPENSBI_COMMIT $OPENSBI_SIGNER "$B/src/opensbi-$OPENSBI_TAG"

# both trees are built from `git archive` of the pinned commit: whatever lies in the
# checked-out directories (edits, stray files) never reaches the build
mkdir -p "$B/work"
OSRC=$B/work/opensbi-$OPENSBI_TAG
rm -rf "$OSRC"; mkdir -p "$OSRC"
git -C "$B/src/opensbi-$OPENSBI_TAG" archive "$OPENSBI_COMMIT" | tar -x -C "$OSRC"

# OpenSBI generic, fw_dynamic (position independent). O= must exist (readlink -f on FreeBSD)
OSBI=$B/out/opensbi-$OPENSBI_TAG
rm -rf "$OSBI"; mkdir -p "$OSBI"
gmake -C "$OSRC" O="$OSBI" PLATFORM=generic CROSS_COMPILE=$CROSS \
    -j"$JOBS" > "$B/out/opensbi.log" 2>&1 || die "OpenSBI build failed, see $B/out/opensbi.log"
FWDYN=$OSBI/platform/generic/firmware/fw_dynamic.bin
[ -s "$FWDYN" ] || die "no $FWDYN"

# U-Boot: clean copy of the checked tree + our patch + public key as a dtsi
W=$B/work/u-boot-$VARIANT
rm -rf "$W"; mkdir -p "$W"
git -C "$B/src/u-boot-$UBOOT_TAG" archive "$UBOOT_COMMIT" | tar -x -C "$W"
for p in "$HERE"/patches/*.patch; do
    (cd "$W" && git apply --whitespace=nowarn "$p") || die "patch $p does not apply"
done
[ -s "$KEYDIR/pubkey-dev.dtb" ] || die "no $KEYDIR/pubkey-dev.dtb"
{
    echo "// generated by mkuboot.sh from $(basename "$KEYDIR")/pubkey-dev.dtb: FIT key, required = conf"
    dtc -q -I dtb -O dts "$KEYDIR/pubkey-dev.dtb" | sed '/^\/dts-v1\/;/d'
} > "$W/arch/riscv/dts/lamp-key.dtsi"
grep -q 'required = "conf"' "$W/arch/riscv/dts/lamp-key.dtsi" || die "key dtsi: no required = conf"

O=$B/out/u-boot-$VARIANT
rm -rf "$O"; mkdir -p "$O"

# built-in boot logic (dev): made again from boot-v4.cmd, must be the committed file
ENVF=
if [ "$VARIANT" = dev ]; then
    ENVF=$O/lsysboot-$VARIANT.env
    sh "$HERE/mkbootenv.sh" "$LS/install/boot-v4.cmd" "$VARIANT" > "$ENVF" || die "mkbootenv.sh failed"
    cmp -s "$ENVF" "$HERE/lsysboot-$VARIANT.env" \
        || die "lsysboot-$VARIANT.env is not mkbootenv.sh of install/boot-v4.cmd: make it again and commit"
fi
BUILD_ID=$(cat "$HERE"/patches/*.patch "$HERE/lamp-jh7110.config" "$HERE/variant-$VARIANT.config" "$KEYDIR/pubkey-dev.dtb" ${ENVF:+"$ENVF"} | sha256 -q)
MK="gmake -C $W O=$O CROSS_COMPILE=$CROSS HOSTCC=cc HOSTLDFLAGS=-L/usr/local/lib"
$MK "HOSTCFLAGS=-idirafter /usr/local/include" starfive_visionfive2_defconfig > "$O/build.log" 2>&1
cat "$HERE/lamp-jh7110.config" "$HERE/variant-$VARIANT.config" >> "$O/.config"
echo 'CONFIG_DEVICE_TREE_INCLUDES="starfive-visionfive2-u-boot.dtsi lamp-key.dtsi"' >> "$O/.config"
echo "CONFIG_LAMPSYSTEM_BUILD_ID=\"$BUILD_ID\"" >> "$O/.config"
[ -z "$ENVF" ] || echo "CONFIG_ENV_DEFAULT_ENV_TEXT_FILE=\"$ENVF\"" >> "$O/.config"
$MK "HOSTCFLAGS=-idirafter /usr/local/include" olddefconfig >> "$O/build.log" 2>&1

# every line of the fragments must survive olddefconfig (otherwise the trim is a lie)
lost=$(cat "$HERE/lamp-jh7110.config" "$HERE/variant-$VARIANT.config" | while IFS= read -r l; do
    case $l in
    CONFIG_*=*) grep -qxF -- "$l" "$O/.config" || echo "  lost: $l" ;;
    "# CONFIG_"*" is not set")
        s=${l#\# }; s=${s%% *}
        if grep -q "^$s=" "$O/.config"; then echo "  still on: $s"; fi ;;
    esac
done)
[ -z "$lost" ] || die "fragment not applied by Kconfig:
$lost"
grep -qx "CONFIG_LAMPSYSTEM_BUILD_ID=\"$BUILD_ID\"" "$O/.config" || die "build id not in .config"
[ -z "$ENVF" ] || grep -qx "CONFIG_ENV_DEFAULT_ENV_TEXT_FILE=\"$ENVF\"" "$O/.config" || die "env file not in .config"

$MK "HOSTCFLAGS=-idirafter /usr/local/include" OPENSBI="$FWDYN" -j"$JOBS" >> "$O/build.log" 2>&1 \
    || die "U-Boot build failed, see $O/build.log"

# what must not be in U-Boot proper at all (the trim, checked on the linked binary;
# nm output to a file first: `nm | grep -q` under pipefail would hide a match)
${CROSS}nm "$O/u-boot" > "$O/u-boot.syms" || die "nm failed"
bad=$(grep -E -i ' (cadence_qspi|spi_flash_probe|spi_nor_|env_sf_|eqos_|xhci_|usb_init|pci_init|nvme_|efi_init_obj|net_init|mmc_hwpart)' "$O/u-boot.syms" | head -5 || true)  # no match = fine
[ -z "$bad" ] || die "trimmed U-Boot still has:
$bad"
if grep -q '^# CONFIG_MMC_WRITE is not set' "$HERE/variant-$VARIANT.config"; then
    if grep -q ' mmc_bwrite$' "$O/u-boot.syms"; then die "MMC write support still built in"; fi
fi
# the commands in the binary: exactly the committed white list (AD-89), nothing more or less
grep -o '_u_boot_list_2_cmd_2_[a-z0-9_.]*' "$O/u-boot.syms" | sed 's/_u_boot_list_2_cmd_2_//' | LC_ALL=C sort -u > "$O/commands.txt"
diff -u "$HERE/commands-$VARIANT.txt" "$O/commands.txt" > "$O/commands.diff" \
    || die "commands in the binary differ from commands-$VARIANT.txt:
$(cat "$O/commands.diff")"
# the built-in logic really is the default env of this binary
if [ -n "$ENVF" ]; then
    grep -q 'run lsys_cpu0' "$O/u-boot-nodtb.bin" || die "built-in boot logic not in u-boot-nodtb.bin"
fi

CTL=$O/dts/upstream/src/riscv/starfive/jh7110-milkv-marscm-lite.dtb
[ -s "$CTL" ] || CTL=$O/u-boot.dtb
fdtget "$CTL" /signature/key-lampsystem-dev required >/dev/null || die "control DT has no key"

# chain FIT: U-Boot proper as a "kernel" (bootm on RISC-V jumps with a0 = hart, a1 = DTB,
# exactly U-Boot's own S-mode entry), control DT as its fdt. Not signed: the stock U-Boot
# does not check signatures; this file never goes to flash.
cp "$O/u-boot-nodtb.bin" "$O/chain-u-boot.bin"
cp "$CTL" "$O/chain-ctl.dtb"
sed -e "s/@UBOOT@/$UBOOT_TAG$(grep '^CONFIG_LOCALVERSION=' "$O/.config" | cut -d'"' -f2)/" \
    "$HERE/u-boot-chain.its" > "$O/u-boot-chain.its"
(cd "$O" && ./tools/mkimage -f u-boot-chain.its u-boot-chain.itb) >> "$O/build.log" 2>&1 \
    || die "mkimage chain FIT failed"
# boot.scr v5 loads it (as lampsystem/u-boot-lamp.itb on the ESP) only below 2 MiB
# (lampslot layout::CHAIN_MAX_BYTES); a larger one would leave the stand on the stock way.
[ "$(stat -f %z "$O/u-boot-chain.itb")" -lt 2097152 ] || die "u-boot-chain.itb is 2 MiB or more: boot.scr v5 would not load it"

(cd "$O" && sha256 -r u-boot-chain.itb u-boot-nodtb.bin chain-ctl.dtb u-boot.itb \
    spl/u-boot-spl.bin.normal.out "$FWDYN") > "$O/SHA256SUMS"
{
    echo "u-boot $UBOOT_TAG $UBOOT_COMMIT (signed by $UBOOT_SIGNER)"
    echo "opensbi $OPENSBI_TAG $OPENSBI_COMMIT (signed by $OPENSBI_SIGNER)"
    echo "patches: $(cd "$HERE/patches" && sha256 -q ./*.patch | tr '\n' ' ')"
    [ -z "$ENVF" ] || echo "env: $(sha256 -q "$ENVF") lsysboot-$VARIANT.env"
    echo "build id: $BUILD_ID (/chosen/lampsystem,uboot)"
    echo "fragments: $(sha256 -q "$HERE/lamp-jh7110.config" "$HERE/variant-$VARIANT.config" | tr '\n' ' ')"
    echo "toolchain: $(${CROSS}gcc --version | head -1)"
} > "$O/BUILDINFO"
ls -l "$O/u-boot-chain.itb" "$O/u-boot-nodtb.bin"
echo "mkuboot: $VARIANT ok -> $O (u-boot-chain.itb, SHA256SUMS, BUILDINFO)"
