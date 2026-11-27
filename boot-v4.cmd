# LampSystem boot, mark1 (Mars CM Lite, U-Boot 2026.01): boot.cmd VERSION 4.
# Source of /boot.scr on the ESP: mkbootscr.sh <dir> v4 -> boot-v4.scr (dev,
# everything here) or mkbootscr.sh <dir> prod -> boot-prod.scr (the DEV blocks
# removed: no lsys_force, no cmdline, no v3/ESP/FreeBSD part; reset at the end).
# mkbootscr.sh <dir> v5 -> boot-v5.cmd, boot-v5.scr: the stand's boot.scr until our own
# U-Boot is in the SPI flash (epic-bootloader E3, AD-87): v4 plus the "#@CHAIN@ " lines
# (comments everywhere else), which first try to chain-load our U-Boot from the ESP.
# Doc: ../update-design.md sections 3 (records, table 3.3) and 16.
# Model and tests: lampamp-server/crates/lampslot (uboot_model.rs: the same
# logic in Rust; tests/boot_cmd.rs: the numbers here = layout.rs; the sandbox
# run: install/sandbox/run-v4.sh, run-v4-esp.sh).
#
# Raw slots on the eMMC (mmc 0, hw partition 0), absolute LBAs, used only when
# the GPT (primary or backup) has lsys-state at 0x20800, 0x2000 sectors (else
# blind boot, no record read, nothing written):
#   BOOT record copy 0 at 0x20800, copy 1 at 0x21800 (512 bytes each, U-Boot
#   `env export -c`: CRC32 + name=value); slots a 0x22800, b 0x62800, r 0xA2800
#   (FIT, at most 0x40000 sectors); blind-boot counter at 0x22000.
#   Only the listed lsys_* names are imported.
# Old hush re-parses the text it substitutes for ${...}: a quote, ';' or 0x04
# in an imported value would run commands.  So every imported value is first
# rewritten in place by `setexpr <var> gsub` (reads the variable by name, no
# substitution): bytes outside [0-9a-zA-Z_.-] become '%'; then each value must
# be canonical (exact flags, lowercase hex without leading zero, <= 8 digits),
# else the copy is invalid.  lampslot::record::BootRecord::from_uboot is the
# same rule.
# Writes: one BOOT sector for a trial count or a rollback (read back and
# compared), the blind counter before a blind attempt (only if the GPT says
# this layout); a confirmed boot writes nothing.  Never saveenv, never SPI.
#
#   no valid copy          -> blind: slots with a FIT header, starting at
#                             slot (counter mod 3) of a, b, r; counter + 1 each
#   trial, tries < budget  -> watchdog checked first (not armable: not counted,
#                             not booted); tries+1 written and read back, then
#                             the active slot with the watchdog
#   trial, tries >= budget, or the trial's bootm returned / no data
#                          -> failed=<act>, <act>_ok=0, active=<other>,
#                             trial=0, tries=0 written; the other slot
#   no trial               -> active if ok, then the other if ok (no write)
#   nothing booted         -> lsys-r if r_len != 0; then dev: the v3 ESP
#                             logic, prod: reset
# Watchdog 120 s for every raw boot; not armable -> a trial is not booted,
# anything else boots without it.
#
# dev only, one-shot at the U-Boot prompt:
#   setenv lsys_force a|b|r; boot  -> that raw slot (length from its FIT
#       header), not counted, no record write, no watchdog
#   setenv lsys_force esp; boot    -> skip the raw slots: v3 logic only
#   setenv lsys_force freebsd|lampsystem; boot -> as in v3 (raw slots skipped)
#
# The same text is the boot logic built into our own U-Boot (epic-bootloader
# AD-88): lampsystem/boot/uboot/mkbootenv.sh makes its bootcmd from this file.
# There the "# @SCR-BEGIN@" .. "# @SCR-END@" blocks (what only boot.scr needs or
# can do: the v3/ESP/FreeBSD part, the attempt without the CPU clock) are left
# out and the "#@UBOOT@ " lines are enabled: the CPU record (LBA 0x22400) and
# `lsyscpu` before every raw bootm (AD-86):
#   record invalid / mhz=3e8      -> 1000 MHz, nothing written
#   mhz=5dc try=2                 -> mhz=3e8 try=0 fail=1 written; 1000 MHz
#   mhz=5dc boot=1 (the last 1500 start did not reach the OS)
#                                 -> miss=1 (2nd time: mhz=3e8 fail=1) written; 1000 MHz
#   mhz=5dc otherwise             -> 1500 MHz for a slot whose signed configuration
#                                    has lampsystem,cpu-max = <1500>, after boot=1
#                                    (try 1 -> 2) is written and read back
#   bootm returned at 1500        -> the same slot again at 1000 MHz (re-read,
#                                    watchdog re-armed), lsys_cpufb=1 ->
#                                    /chosen/lampsystem,cpu-fallback
# For boot.scr (stock U-Boot) these lines are comments: v4 does not change.
echo "== LampSystem boot.scr 4 (${devtype} ${devnum}:${distro_bootpart})"
setenv lsys_r0 0x45900000
setenv lsys_r1 0x45a00000
setenv lsys_wb 0x45b00000
setenv lsys_rk 0x45c00000
setenv lsys_fit 0x82000000
setenv lsys_wdtdev watchdog@13070000
setenv lsys_fdt0 ${fdtaddr}
setenv lsys_fdtw 0
setenv lsys_go raw
setenv lsys_cur none
setenv lsys_res -
#@UBOOT@ setenv lsys_rc 0x45d00000
#@UBOOT@ setenv lsys_cpu -
#@UBOOT@ setenv lsys_cpu15 0
#@UBOOT@ setenv lsys_cpuw 0
#@UBOOT@ setenv lsys_cpufb 0
# Without regex support in setexpr (CONFIG_REGEX) imported values cannot be
# sanitized: then no record is read at all (blind boot, counter not used).
setenv lsys_rx abc
setexpr lsys_rx gsub "[^a-b]" X
setenv lsys_rxok 0
if test "x${lsys_rx}" = xabX; then
	setenv lsys_rxok 1
else
	echo "!!! LampSystem: setexpr has no regex: boot records ignored"
fi
#@PROD@ setenv bootargs
# @DEV-BEGIN@
setenv lsys_cmdline
if test "x${lsys_force}" = xesp || test "x${lsys_force}" = xfreebsd || test "x${lsys_force}" = xlampsystem; then
	echo "LampSystem: lsys_force=${lsys_force}: raw slots skipped"
	setenv lsys_go esp
fi
mw.b ${lsys_r0} 0 0x1000
if test ${lsys_rxok} = 1 && load ${devtype} ${devnum}:${distro_bootpart} ${lsys_r0} lampsystem/cmdline 0xfff; then
	env import -t ${lsys_r0} - lsys_cmdline
	setexpr lsys_cmdline gsub "[^0-9a-zA-Z_.,:/=+ -]" "%"
	# the boot.scr mark is the script's alone: never from the ESP
	setexpr lsys_cmdline gsub "lampsystem.via=bootscr" "lampsystem.via=esp"
fi
setenv bootargs "${lsys_cmdline}"
# @DEV-END@
# The kernel command line without the boot.scr mark (prod: empty).
setenv lsys_args "${bootargs}"
# --- macros -------------------------------------------------------------
setenv lsys_clr 'setenv lsys_magic; setenv lsys_seq; setenv lsys_active; setenv lsys_trial; setenv lsys_tries; setenv lsys_budget; setenv lsys_a_ok; setenv lsys_b_ok; setenv lsys_a_len; setenv lsys_b_len; setenv lsys_r_len; setenv lsys_failed'
# every imported value: bytes outside [0-9a-zA-Z_.-] -> '%' (in place, no substitution)
setenv lsys_san 'setexpr lsys_magic gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lsys_seq gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lsys_active gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lsys_trial gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lsys_tries gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lsys_budget gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lsys_a_ok gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lsys_b_ok gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lsys_a_len gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lsys_b_len gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lsys_r_len gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lsys_failed gsub "[^0-9a-zA-Z_.-]" "%"'
# ${lsys_n} must be canonical hex (0, or [1-9a-f] then up to 7 more); else lsys_iv=0
setenv lsys_chkn 'setenv lsys_k x${lsys_n}; setexpr lsys_k sub x0 OK; setexpr lsys_k sub "x[1-9a-f][0-9a-f]?[0-9a-f]?[0-9a-f]?[0-9a-f]?[0-9a-f]?[0-9a-f]?[0-9a-f]?" OK; if test "x${lsys_k}" != xOK; then setenv lsys_iv 0; fi'
setenv lsys_chk1 'if test "x${lsys_magic}" != xLSYS1; then setenv lsys_iv 0; fi; if test "x${lsys_active}" != xa && test "x${lsys_active}" != xb; then setenv lsys_iv 0; fi; if test "x${lsys_trial}" != x0 && test "x${lsys_trial}" != x1; then setenv lsys_iv 0; fi; if test "x${lsys_a_ok}" != x0 && test "x${lsys_a_ok}" != x1; then setenv lsys_iv 0; fi; if test "x${lsys_b_ok}" != x0 && test "x${lsys_b_ok}" != x1; then setenv lsys_iv 0; fi; if test "x${lsys_failed}" != x- && test "x${lsys_failed}" != xa && test "x${lsys_failed}" != xb && test "x${lsys_failed}" != xr; then setenv lsys_iv 0; fi'
setenv lsys_chk2 'setenv lsys_n ${lsys_seq}; run lsys_chkn; setenv lsys_n ${lsys_tries}; run lsys_chkn; setenv lsys_n ${lsys_budget}; run lsys_chkn; setenv lsys_n ${lsys_a_len}; run lsys_chkn; setenv lsys_n ${lsys_b_len}; run lsys_chkn; setenv lsys_n ${lsys_r_len}; run lsys_chkn'
# import the copy at ${lsys_rb}; lsys_iv=1 if valid (CRC, all 12 present and canonical)
setenv lsys_imp 'setenv lsys_iv 0; run lsys_clr; if test ${lsys_rxok} = 1 && env import -c ${lsys_rb} 0x200 lsys_magic lsys_seq lsys_active lsys_trial lsys_tries lsys_budget lsys_a_ok lsys_b_ok lsys_a_len lsys_b_len lsys_r_len lsys_failed; then setenv lsys_iv 1; run lsys_san; run lsys_chk1; run lsys_chk2; fi'
setenv lsys_norm 'if itest ${lsys_budget} -gt 3; then setenv lsys_budget 3; fi'
# write the record (seq+1) to the copy that is not current, read it back; lsys_saved=1 on success
setenv lsys_save 'setenv lsys_saved 0; if itest ${lsys_seq} -lt 7fffffff; then setexpr lsys_seq ${lsys_seq} + 1; mw.b ${lsys_wb} 0 0x200; if env export -c -s 0x200 ${lsys_wb} lsys_magic lsys_seq lsys_active lsys_trial lsys_tries lsys_budget lsys_a_ok lsys_b_ok lsys_a_len lsys_b_len lsys_r_len lsys_failed; then if mmc write ${lsys_wb} ${lsys_wlba} 1; then mw.b ${lsys_rk} 0 0x200; if mmc read ${lsys_rk} ${lsys_wlba} 1 && cmp.b ${lsys_wb} ${lsys_rk} 0x200; then setenv lsys_saved 1; if test ${lsys_wlba} = 0x20800; then setenv lsys_wlba 0x21800; else setenv lsys_wlba 0x20800; fi; fi; fi; fi; fi; if test ${lsys_saved} != 1; then echo "!!! LampSystem: boot record write failed"; fi'
setenv lsys_setlba 'if test ${lsys_t} = a; then setenv lsys_lba 0x22800; elif test ${lsys_t} = b; then setenv lsys_lba 0x62800; else setenv lsys_lba 0xA2800; fi'
setenv lsys_setlen 'if test ${lsys_t} = a; then setenv lsys_len ${lsys_a_len}; elif test ${lsys_t} = b; then setenv lsys_len ${lsys_b_len}; else setenv lsys_len ${lsys_r_len}; fi'
setenv lsys_isok 'setenv lsys_k 0; if test ${lsys_t} = a; then setenv lsys_k ${lsys_a_ok}; fi; if test ${lsys_t} = b; then setenv lsys_k ${lsys_b_ok}; fi'
# length of the FIT in slot ${lsys_t} from its FDT header (blind and debug boots)
setenv lsys_hdr 'setenv lsys_len 0; setenv lsys_tot; mw.b ${lsys_fit} 0 0x200; if mmc read ${lsys_fit} ${lsys_lba} 1; then if fdt addr ${lsys_fit}; then setenv lsys_fdtw 1; if fdt header get lsys_tot totalsize; then setexpr lsys_len 0${lsys_tot} + 1ff; setexpr lsys_len ${lsys_len} / 200; fi; fi; fi'
# lampsystem.via=bootscr: U-Boot puts bootargs into /chosen/bootargs of the DTB it
# hands over (also for the prod kernel, which takes nothing from them); lampsysd
# and lampinit write boot records only for a boot that carries the mark.  A
# debug boot (lsys_force) and a bootm typed by hand do not (update-design.md 17.7 L1).
setenv lsys_bootm 'setenv bootargs "${lsys_args} lampsystem.via=bootscr"; bootm ${lsys_fit}#slot-${lsys_t}'
setenv lsys_bootmd 'setenv bootargs "${lsys_args}"; bootm ${lsys_fit}#slot-${lsys_t}'
# one attempt: slot ${lsys_t}, ${lsys_len} sectors at ${lsys_lba}, mode trial|normal|blind|debug;
# returns only if it did not boot: lsys_res = nodata | nowdt | failed (bootm returned)
# @SCR-BEGIN@
setenv lsys_try1 'setenv lsys_res nodata; if itest 0${lsys_len} -ne 0 && itest 0${lsys_len} -le 40000; then if mmc read ${lsys_fit} ${lsys_lba} ${lsys_len}; then setenv lsys_res nowdt; if test ${lsys_mode} = debug; then echo "LampSystem: slot ${lsys_t} (debug: not counted, no watchdog)"; run lsys_bootmd; setenv lsys_res failed; elif wdt dev ${lsys_wdtdev} && wdt start 120000; then echo "LampSystem: slot ${lsys_t} (${lsys_mode}), watchdog 120 s"; run lsys_bootm; wdt stop; setenv lsys_res failed; elif test ${lsys_mode} != trial; then echo "LampSystem: slot ${lsys_t} (${lsys_mode}) WITHOUT watchdog"; run lsys_bootm; setenv lsys_res failed; else echo "!!! LampSystem: watchdog not armed: trial of slot ${lsys_t} not booted"; fi; fi; fi; if test ${lsys_res} = nodata; then echo "!!! LampSystem: slot ${lsys_t}: no image (${lsys_len} sectors)"; fi; if test ${lsys_res} = failed; then echo "!!! LampSystem: slot ${lsys_t} did not boot"; fi'
# @SCR-END@
# Own U-Boot: the same, plus the CPU clock (lsys_cpuset, only with the watchdog armed;
# without it 1000 MHz), the retry at 1000 MHz when bootm returned at 1500 (lsys_cpuretry),
# and debug boots stop the watchdog U-Boot started itself (WATCHDOG_AUTOSTART) and
# leave the clock as set by hand.  After a bootm that returned the watchdog is NOT
# stopped: it stays serviced while U-Boot runs, so a hang reading the next slot resets.
#@UBOOT@ setenv lsys_try1 'setenv lsys_res nodata; if itest 0${lsys_len} -ne 0 && itest 0${lsys_len} -le 40000; then if mmc read ${lsys_fit} ${lsys_lba} ${lsys_len}; then setenv lsys_res nowdt; if test ${lsys_mode} = debug; then echo "LampSystem: slot ${lsys_t} (debug: not counted, no watchdog, CPU as set)"; if wdt dev ${lsys_wdtdev}; then wdt stop; fi; run lsys_bootmd; setenv lsys_res failed; elif wdt dev ${lsys_wdtdev} && wdt start 120000; then run lsys_cpuset; echo "LampSystem: slot ${lsys_t} (${lsys_mode}), watchdog 120 s, CPU ${lsys_cpu} MHz"; run lsys_bootm; if test "x${lsys_cpu}" = x1500; then run lsys_cpuretry; fi; setenv lsys_res failed; elif test ${lsys_mode} != trial; then setenv lsys_want 1000; run lsys_cpugo; echo "LampSystem: slot ${lsys_t} (${lsys_mode}) WITHOUT watchdog, CPU ${lsys_cpu} MHz"; run lsys_bootm; setenv lsys_res failed; else echo "!!! LampSystem: watchdog not armed: trial of slot ${lsys_t} not booted"; fi; fi; fi; if test ${lsys_res} = nodata; then echo "!!! LampSystem: slot ${lsys_t}: no image (${lsys_len} sectors)"; fi; if test ${lsys_res} = failed; then echo "!!! LampSystem: slot ${lsys_t} did not boot"; fi'
# set the clock to ${lsys_want} MHz unless the script already did; lsys_cpu = what it is
# now (- = unknown); a failed 1500 leaves the clock as it was, then 1000 is set
#@UBOOT@ setenv lsys_cpugo 'if test "x${lsys_cpu}" != "x${lsys_want}"; then if lsyscpu ${lsys_want}; then setenv lsys_cpu ${lsys_want}; else setenv lsys_cpu -; if test ${lsys_want} = 1500 && lsyscpu 1000; then setenv lsys_cpu 1000; fi; fi; fi'
# the clock for this attempt: 1500 only if the CPU record allows it (lsys_cpu15), the
# slot's configuration carries lampsystem,cpu-max = <1500> (covered by its signature,
# which bootm checks next; the value is sanitized like an imported one) and the record
# write before the first 1500 of this boot was read back
#@UBOOT@ setenv lsys_cpuset 'setenv lsys_want 1000; if test ${lsys_cpu15} = 1; then setenv lsys_cmax -; if fdt addr ${lsys_fit}; then setenv lsys_fdtw 1; fdt get value lsys_cmax /configurations/slot-${lsys_t} lampsystem,cpu-max; fi; setexpr lsys_cmax gsub "[^0-9a-zA-Z_.-]" "%" || setenv lsys_cmax -; if test "x${lsys_cmax}" = x0x000005DC; then if test ${lsys_cpuw} != 1; then run lsys_cmark; fi; if test ${lsys_cpuw} = 1; then setenv lsys_want 1500; fi; fi; fi; run lsys_cpugo'
# the attempt marker: lscpu_boot=1 (and try 1 -> 2) before the first 1500 of this boot
#@UBOOT@ setenv lsys_cmark 'setenv lscpu_boot 1; if test ${lscpu_try} = 1; then setenv lscpu_try 2; fi; run lsys_csave; if test ${lsys_csaved} = 1; then setenv lsys_cpuw 1; else setenv lsys_cpu15 0; echo "!!! LampSystem: CPU record not written: 1000 MHz"; fi'
# bootm returned at 1500 MHz: the same slot once more at 1000 (read again: the read at
# 1500 may have been wrong too), watchdog re-armed; lsys_cpufb=1 -> cpu-fallback in the DT
#@UBOOT@ setenv lsys_cpuretry 'echo "!!! LampSystem: bootm returned at 1500 MHz: slot ${lsys_t} again at 1000 MHz"; setenv lsys_want 1000; run lsys_cpugo; if test "x${lsys_cpu}" = x1000 && mmc read ${lsys_fit} ${lsys_lba} ${lsys_len} && wdt start 120000; then setenv lsys_cpufb 1; run lsys_bootm; setenv lsys_cpufb 0; fi'
# the CPU record at ${lsys_rc}: lsys_cv=1 if valid (CRC, all 6 present and canonical)
#@UBOOT@ setenv lsys_cimp 'setenv lsys_cv 0; setenv lscpu_magic; setenv lscpu_mhz; setenv lscpu_try; setenv lscpu_fail; setenv lscpu_boot; setenv lscpu_miss; if test ${lsys_rxok} = 1 && env import -c ${lsys_rc} 0x200 lscpu_magic lscpu_mhz lscpu_try lscpu_fail lscpu_boot lscpu_miss; then setenv lsys_cv 1; setexpr lscpu_magic gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lscpu_mhz gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lscpu_try gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lscpu_fail gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lscpu_boot gsub "[^0-9a-zA-Z_.-]" "%"; setexpr lscpu_miss gsub "[^0-9a-zA-Z_.-]" "%"; if test "x${lscpu_magic}" != xLSCP1; then setenv lsys_cv 0; fi; if test "x${lscpu_mhz}" != x5dc && test "x${lscpu_mhz}" != x3e8; then setenv lsys_cv 0; fi; if test "x${lscpu_try}" != x0 && test "x${lscpu_try}" != x1 && test "x${lscpu_try}" != x2; then setenv lsys_cv 0; fi; if test "x${lscpu_fail}" != x0 && test "x${lscpu_fail}" != x1; then setenv lsys_cv 0; fi; if test "x${lscpu_boot}" != x0 && test "x${lscpu_boot}" != x1; then setenv lsys_cv 0; fi; setenv lsys_iv 1; setenv lsys_n ${lscpu_miss}; run lsys_chkn; if test ${lsys_iv} != 1; then setenv lsys_cv 0; fi; fi'
# write the CPU record (one copy) and read it back; lsys_csaved=1 on success
#@UBOOT@ setenv lsys_csave 'setenv lsys_csaved 0; mw.b ${lsys_wb} 0 0x200; if env export -c -s 0x200 ${lsys_wb} lscpu_magic lscpu_mhz lscpu_try lscpu_fail lscpu_boot lscpu_miss; then if mmc write ${lsys_wb} 0x22400 1; then mw.b ${lsys_rk} 0 0x200; if mmc read ${lsys_rk} 0x22400 1 && cmp.b ${lsys_wb} ${lsys_rk} 0x200; then setenv lsys_csaved 1; fi; fi; fi; if test ${lsys_csaved} != 1; then echo "!!! LampSystem: CPU record write failed"; fi'
# read the CPU record (this layout only) and decide: lsys_cpu15=1 -> 1500 allowed; during a
# slot trial 1000 and nothing written (a hanging new slot is not a CPU miss, AD-86)
#@UBOOT@ setenv lsys_cpu0 'setenv lsys_cpu15 0; setenv lsys_cv 0; mw.b ${lsys_rc} 0 0x200; if test ${lsys_lay} = 1 && mmc read ${lsys_rc} 0x22400 1; then run lsys_cimp; fi; if test ${lsys_cv} = 1 && test ${lscpu_mhz} = 5dc && test ${lsys_trial} = 1; then echo "LampSystem: slot trial: CPU 1000 MHz, CPU record left as it is"; elif test ${lsys_cv} = 1 && test ${lscpu_mhz} = 5dc; then if test ${lscpu_try} = 2; then echo "!!! LampSystem: CPU 1500 MHz trial not confirmed: back to 1000 MHz"; setenv lscpu_mhz 3e8; setenv lscpu_try 0; setenv lscpu_fail 1; setenv lscpu_boot 0; run lsys_csave; elif test ${lscpu_boot} = 1; then if itest ${lscpu_miss} -ge 1; then echo "!!! LampSystem: a second start at 1500 MHz did not reach the OS: back to 1000 MHz"; setenv lscpu_mhz 3e8; setenv lscpu_try 0; setenv lscpu_fail 1; setenv lscpu_miss 2; else echo "!!! LampSystem: the last start at 1500 MHz did not reach the OS: this one at 1000 MHz"; setenv lscpu_miss 1; fi; setenv lscpu_boot 0; run lsys_csave; else setenv lsys_cpu15 1; fi; fi; if test ${lsys_cv} = 1; then echo "LampSystem: CPU record: mhz ${lscpu_mhz} try ${lscpu_try} fail ${lscpu_fail} boot ${lscpu_boot} miss ${lscpu_miss}, 1500 allowed ${lsys_cpu15}"; else echo "LampSystem: no valid CPU record: 1000 MHz"; fi'
# blind attempt at ${lsys_t}: counter + 1 first (only on this layout), then the slot
setenv lsys_blind1 'run lsys_setlba; run lsys_hdr; if test ${lsys_blindw} = 1 && itest 0${lsys_len} -ne 0 && itest 0${lsys_len} -le 40000 && itest ${lsys_bn} -lt 7fffffff; then setexpr lsys_bn ${lsys_bn} + 1; setenv lsys_bmagic LSYB1; mw.b ${lsys_wb} 0 0x200; if env export -c -s 0x200 ${lsys_wb} lsys_bmagic lsys_bn; then mmc write ${lsys_wb} 0x22000 1; fi; fi; setenv lsys_mode blind; run lsys_try1'
setenv lsys_normal1 'run lsys_isok; if test ${lsys_k} = 1; then run lsys_setlba; run lsys_setlen; setenv lsys_mode normal; run lsys_try1; fi'
# --- v5 only (the stand, epic-bootloader E3, AD-87): chain-load our own U-Boot ---------
# If the GPT is this layout, the CHAIN counter (LBA 0x22401: lsys_chmagic=LSCH1, lsys_chn
# canonical hex; a record not valid = 0, a sector not readable = no chain-load) is below 2
# and the ESP has lampsystem/u-boot-lamp.itb, smaller than 2 MiB, whose FIT hashes check
# (iminfo): watchdog 60 s, CHAIN + 1 written and read back, fdt_high 0x81000000 (below the
# slot FIT at 0x82000000: our U-Boot reads the DT it was given again at its bootm),
# bootargs "lampsystem.chain=1" (into the /chosen of the DT our U-Boot gets: its built-in
# logic resets instead of waiting at its prompt when no slot boots), `bootm` of the
# configuration "chain" (our U-Boot proper on the running OpenSBI).  lampsysd sets CHAIN
# to 0 once the OS is up.  Two chain-loads that did not get there (our U-Boot hung or found
# nothing to boot: the watchdog or its reset; or the power went) leave CHAIN 2: from then
# on this script goes on as v4 on the stock U-Boot.  Nothing of this with lsys_force set,
# without the watchdog, or when the CHAIN write is not read back.
#@CHAIN@ setenv lsys_chok 0
#@CHAIN@ if test "x${lsys_force}" = x && test ${lsys_rxok} = 1 && mmc dev 0 0; then
#@CHAIN@ 	setenv lsys_pst
#@CHAIN@ 	setenv lsys_psz
#@CHAIN@ 	if part start mmc 0 lsys-state lsys_pst && part size mmc 0 lsys-state lsys_psz; then
#@CHAIN@ 		if test "x${lsys_pst}" = x20800 && test "x${lsys_psz}" = x2000; then
#@CHAIN@ 			setenv lsys_chok 1
#@CHAIN@ 		fi
#@CHAIN@ 	fi
#@CHAIN@ fi
#@CHAIN@ if test ${lsys_chok} = 1; then
#@CHAIN@ 	setenv lsys_chmagic
#@CHAIN@ 	setenv lsys_chn
#@CHAIN@ 	setenv lsys_cn 0
#@CHAIN@ 	setenv lsys_chrd 0
#@CHAIN@ 	mw.b ${lsys_r0} 0 0x200
#@CHAIN@ 	if mmc read ${lsys_r0} 0x22401 1; then
#@CHAIN@ 		setenv lsys_chrd 1
#@CHAIN@ 		if env import -c ${lsys_r0} 0x200 lsys_chmagic lsys_chn; then
#@CHAIN@ 			setexpr lsys_chmagic gsub "[^0-9a-zA-Z_.-]" "%"
#@CHAIN@ 			setexpr lsys_chn gsub "[^0-9a-zA-Z_.-]" "%"
#@CHAIN@ 			setenv lsys_iv 1
#@CHAIN@ 			setenv lsys_n ${lsys_chn}
#@CHAIN@ 			run lsys_chkn
#@CHAIN@ 			if test "x${lsys_chmagic}" = xLSCH1 && test ${lsys_iv} = 1; then
#@CHAIN@ 				setenv lsys_cn ${lsys_chn}
#@CHAIN@ 			fi
#@CHAIN@ 		fi
#@CHAIN@ 	fi
#@CHAIN@ 	if test ${lsys_chrd} != 1; then
#@CHAIN@ 		echo "!!! LampSystem: CHAIN counter not readable: not chain-loading own U-Boot"
#@CHAIN@ 	elif itest ${lsys_cn} -ge 2; then
#@CHAIN@ 		echo "LampSystem: CHAIN ${lsys_cn}: the last two chain-loads of own U-Boot did not reach the OS: stock U-Boot path"
#@CHAIN@ 	elif load ${devtype} ${devnum}:${distro_bootpart} 0x90000000 lampsystem/u-boot-lamp.itb 0x200000; then
#@CHAIN@ 		if itest ${filesize} -ge 200000; then
#@CHAIN@ 			echo "!!! LampSystem: lampsystem/u-boot-lamp.itb is 2 MiB or more: not chain-loading"
#@CHAIN@ 		elif iminfo 0x90000000; then
#@CHAIN@ 			if wdt dev ${lsys_wdtdev} && wdt start 60000; then
#@CHAIN@ 				setexpr lsys_chn ${lsys_cn} + 1
#@CHAIN@ 				setenv lsys_chmagic LSCH1
#@CHAIN@ 				setenv lsys_chw 0
#@CHAIN@ 				mw.b ${lsys_wb} 0 0x200
#@CHAIN@ 				if env export -c -s 0x200 ${lsys_wb} lsys_chmagic lsys_chn; then
#@CHAIN@ 					if mmc write ${lsys_wb} 0x22401 1; then
#@CHAIN@ 						mw.b ${lsys_rk} 0 0x200
#@CHAIN@ 						if mmc read ${lsys_rk} 0x22401 1 && cmp.b ${lsys_wb} ${lsys_rk} 0x200; then
#@CHAIN@ 							setenv lsys_chw 1
#@CHAIN@ 						fi
#@CHAIN@ 					fi
#@CHAIN@ 				fi
#@CHAIN@ 				if test ${lsys_chw} = 1; then
#@CHAIN@ 					echo "LampSystem: chain-loading own U-Boot (lampsystem/u-boot-lamp.itb), CHAIN ${lsys_chn}, watchdog 60 s"
#@CHAIN@ 					setenv lsys_chfh "${fdt_high}"
#@CHAIN@ 					setenv fdt_high 0x81000000
#@CHAIN@ 					setenv bootargs lampsystem.chain=1
#@CHAIN@ 					bootm 0x90000000#chain
#@CHAIN@ 					if test "x${lsys_chfh}" = x; then
#@CHAIN@ 						setenv fdt_high
#@CHAIN@ 					else
#@CHAIN@ 						setenv fdt_high ${lsys_chfh}
#@CHAIN@ 					fi
#@CHAIN@ 					setenv bootargs "${lsys_args}"
#@CHAIN@ 					echo "!!! LampSystem: own U-Boot did not start: stock U-Boot path"
#@CHAIN@ 				else
#@CHAIN@ 					echo "!!! LampSystem: CHAIN not written: not chain-loading own U-Boot"
#@CHAIN@ 				fi
#@CHAIN@ 				wdt stop
#@CHAIN@ 			else
#@CHAIN@ 				echo "!!! LampSystem: watchdog not armable: not chain-loading own U-Boot"
#@CHAIN@ 			fi
#@CHAIN@ 		else
#@CHAIN@ 			echo "!!! LampSystem: lampsystem/u-boot-lamp.itb: not a good FIT (iminfo): not chain-loading"
#@CHAIN@ 		fi
#@CHAIN@ 	else
#@CHAIN@ 		echo "LampSystem: no lampsystem/u-boot-lamp.itb on the ESP: stock U-Boot path"
#@CHAIN@ 	fi
#@CHAIN@ fi
# --- read both copies, pick the current one -------------------------------
if test ${lsys_go} = raw; then
	if mmc dev 0 0; then
		# This layout?  Decided once, from the GPT (primary or backup): lsys-state
		# at 0x20800, 0x2000 sectors.  Otherwise (the old layout, where these LBAs
		# are UFS, possibly with a stale record; or a lost GPT) no record is read,
		# no length from a record is used and nothing is written: blind boot only.
		setenv lsys_lay 0
		setenv lsys_pst
		setenv lsys_psz
		if test ${lsys_rxok} = 1 && part start mmc 0 lsys-state lsys_pst && part size mmc 0 lsys-state lsys_psz; then
			if test "x${lsys_pst}" = x20800 && test "x${lsys_psz}" = x2000; then
				setenv lsys_lay 1
			fi
		fi
		if test ${lsys_lay} != 1; then
			echo "LampSystem: not the LampSystem layout (or GPT unreadable): no boot record used"
		fi
		setenv lsys_v0 0
		setenv lsys_v1 0
		setenv lsys_s0 0
		setenv lsys_s1 0
		mw.b ${lsys_r0} 0 0x200
		if test ${lsys_lay} = 1 && mmc read ${lsys_r0} 0x20800 1; then
			setenv lsys_rb ${lsys_r0}
			run lsys_imp
			setenv lsys_v0 ${lsys_iv}
			if test ${lsys_iv} = 1; then
				setenv lsys_s0 ${lsys_seq}
			fi
		fi
		mw.b ${lsys_r1} 0 0x200
		if test ${lsys_lay} = 1 && mmc read ${lsys_r1} 0x21800 1; then
			setenv lsys_rb ${lsys_r1}
			run lsys_imp
			setenv lsys_v1 ${lsys_iv}
			if test ${lsys_iv} = 1; then
				setenv lsys_s1 ${lsys_seq}
			fi
		fi
		if test ${lsys_v0} = 1; then
			setenv lsys_cur 0
		fi
		if test ${lsys_v1} = 1; then
			if test ${lsys_cur} = none; then
				setenv lsys_cur 1
			elif itest ${lsys_s1} -gt ${lsys_s0}; then
				setenv lsys_cur 1
			fi
		fi
		if test ${lsys_cur} = 0; then
			setenv lsys_rb ${lsys_r0}
			setenv lsys_wlba 0x21800
		fi
		if test ${lsys_cur} = 1; then
			setenv lsys_rb ${lsys_r1}
			setenv lsys_wlba 0x20800
		fi
		run lsys_clr
		if test ${lsys_cur} != none; then
			run lsys_imp
			if test ${lsys_iv} = 1; then
				run lsys_norm
			else
				setenv lsys_cur none
				run lsys_clr
			fi
		fi
	else
		echo "!!! LampSystem: no mmc 0: raw slots skipped"
		setenv lsys_go esp
	fi
fi
# @DEV-BEGIN@
# --- debug: one raw slot by hand -------------------------------------------
if test ${lsys_go} = raw; then
	if test "x${lsys_force}" = xa || test "x${lsys_force}" = xb || test "x${lsys_force}" = xr; then
		setenv lsys_t ${lsys_force}
		run lsys_setlba
		run lsys_hdr
		setenv lsys_mode debug
		run lsys_try1
		setenv lsys_go esp
	fi
fi
# @DEV-END@
# --- no valid copy: blind boot ---------------------------------------------
if test ${lsys_go} = raw; then
	if test ${lsys_cur} = none; then
		setenv lsys_blindw ${lsys_lay}
		setenv lsys_bmagic
		setenv lsys_bn
		setenv lsys_bv 0
		mw.b ${lsys_r1} 0 0x200
		if test ${lsys_lay} = 1 && mmc read ${lsys_r1} 0x22000 1; then
			if env import -c ${lsys_r1} 0x200 lsys_bmagic lsys_bn; then
				setexpr lsys_bmagic gsub "[^0-9a-zA-Z_.-]" "%"
				setexpr lsys_bn gsub "[^0-9a-zA-Z_.-]" "%"
				setenv lsys_iv 1
				setenv lsys_n ${lsys_bn}
				run lsys_chkn
				if test "x${lsys_bmagic}" = xLSYB1 && test ${lsys_iv} = 1; then
					setenv lsys_bv 1
				fi
			fi
		fi
		if test ${lsys_bv} != 1; then
			setenv lsys_bn 0
		fi
		setexpr lsys_bi ${lsys_bn} % 3
		echo "LampSystem: no valid boot record: blind boot, counter ${lsys_bn}, counter writes ${lsys_blindw}"
		if test ${lsys_bi} = 0; then
			setenv lsys_t a
			run lsys_blind1
			setenv lsys_t b
			run lsys_blind1
			setenv lsys_t r
			run lsys_blind1
		elif test ${lsys_bi} = 1; then
			setenv lsys_t b
			run lsys_blind1
			setenv lsys_t r
			run lsys_blind1
			setenv lsys_t a
			run lsys_blind1
		else
			setenv lsys_t r
			run lsys_blind1
			setenv lsys_t a
			run lsys_blind1
			setenv lsys_t b
			run lsys_blind1
		fi
		setenv lsys_go esp
	fi
fi
# --- the record ------------------------------------------------------------
if test ${lsys_go} = raw; then
	setenv lsys_o b
	if test ${lsys_active} = b; then
		setenv lsys_o a
	fi
	echo "LampSystem: record ${lsys_cur} seq ${lsys_seq}: active ${lsys_active} trial ${lsys_trial} tries ${lsys_tries}/${lsys_budget} ok a${lsys_a_ok} b${lsys_b_ok} len ${lsys_a_len}/${lsys_b_len}/${lsys_r_len} failed ${lsys_failed}"
#@UBOOT@ 	run lsys_cpu0
	if test ${lsys_trial} = 1; then
		setenv lsys_back 0
		if itest ${lsys_tries} -lt ${lsys_budget}; then
			setenv lsys_wok 0
			if wdt dev ${lsys_wdtdev} && wdt start 120000; then
# our U-Boot: the watchdog stays armed (and serviced) from here on (Fable E2 M2)
# @SCR-BEGIN@
				wdt stop
# @SCR-END@
				setenv lsys_wok 1
			fi
			if test ${lsys_wok} = 1; then
				setexpr lsys_tries ${lsys_tries} + 1
				run lsys_save
				if test ${lsys_saved} = 1; then
					echo "LampSystem: trial boot ${lsys_tries} of ${lsys_budget} of slot ${lsys_active}"
					setenv lsys_t ${lsys_active}
					run lsys_setlba
					run lsys_setlen
					setenv lsys_mode trial
					run lsys_try1
					if test ${lsys_res} != nowdt; then
						setenv lsys_back 1
					fi
				else
					echo "!!! LampSystem: trial not counted: not booting it"
				fi
			else
				echo "!!! LampSystem: watchdog not armable: trial not counted, not booted"
			fi
		else
			echo "LampSystem: slot ${lsys_active} not confirmed after ${lsys_tries} trial boots"
			setenv lsys_back 1
		fi
		if test ${lsys_back} = 1; then
			echo "LampSystem: rollback: slot ${lsys_active} failed, back to ${lsys_o}"
			setenv lsys_failed ${lsys_active}
			if test ${lsys_active} = a; then
				setenv lsys_a_ok 0
			else
				setenv lsys_b_ok 0
			fi
			setenv lsys_active ${lsys_o}
			setenv lsys_o ${lsys_failed}
			setenv lsys_trial 0
			setenv lsys_tries 0
			run lsys_save
		fi
	fi
	if test ${lsys_trial} = 1; then
		setenv lsys_t ${lsys_o}
		run lsys_normal1
	else
		setenv lsys_t ${lsys_active}
		run lsys_normal1
		setenv lsys_t ${lsys_o}
		run lsys_normal1
	fi
	if itest ${lsys_r_len} -ne 0; then
		echo "LampSystem: neither a nor b booted: rescue slot"
		setenv lsys_t r
		run lsys_setlba
		run lsys_setlen
		setenv lsys_mode normal
		run lsys_try1
	fi
	setenv lsys_go esp
fi
if test ${lsys_fdtw} = 1; then
	setenv fdtaddr ${lsys_fdt0}
fi
#@PROD@ echo "!!! LampSystem: no slot booted: reset"
#@PROD@ while true; do reset; done
# @DEV-BEGIN@
# Chain-loaded by the stand's boot.scr v5 (bootargs "lampsystem.chain=1" in /chosen of the
# control DT): not the prompt, which feeds the watchdog and would hold the stand -- a reset,
# and v5 counts the chain-load (Fable E3 H1).
#@UBOOT@ setenv lsys_chm -
#@UBOOT@ if fdt addr ${fdtcontroladdr}; then fdt get value lsys_chm /chosen bootargs; fi
#@UBOOT@ setenv fdtaddr ${lsys_fdt0}
#@UBOOT@ setexpr lsys_chm gsub "[^0-9a-zA-Z_.=-]" "%" || setenv lsys_chm -
#@UBOOT@ if test "x${lsys_chm}" = xlampsystem.chain=1; then echo "!!! LampSystem: no raw slot booted, chain-loaded by boot.scr v5: reset"; reset; fi
#@UBOOT@ echo "!!! LampSystem: no raw slot booted: U-Boot prompt"
# @SCR-BEGIN@
echo "== LampSystem: no raw slot booted: v3 logic (ESP)"
# --- v3 (boot.cmd version 3; imported values sanitized like the records) -----
setenv lsys_st 0x45900000
setenv lsys_fit 0x82000000
setenv lsys_slot
setenv lsys_tries
setenv lsys_cmdline
setenv lsys_go 0
mw.b ${lsys_st} 0 0x1000
if test ${lsys_rxok} = 1 && load ${devtype} ${devnum}:${distro_bootpart} ${lsys_st} lampsystem/cmdline 0xfff; then
	env import -t ${lsys_st} - lsys_cmdline
	setexpr lsys_cmdline gsub "[^0-9a-zA-Z_.,:/=+ -]" "%"
	# the boot.scr mark is the script's alone: never from the ESP
	setexpr lsys_cmdline gsub "lampsystem.via=bootscr" "lampsystem.via=esp"
fi
mw.b ${lsys_st} 0 0x1000
if test ${lsys_rxok} = 1 && load ${devtype} ${devnum}:${distro_bootpart} ${lsys_st} lsstate/state 0x40; then
	env import -t ${lsys_st} - lsys_slot lsys_tries
	setexpr lsys_slot gsub "[^0-9a-zA-Z_.-]" "%"
	setexpr lsys_tries gsub "[^0-9a-zA-Z_.-]" "%"
fi
if test "${lsys_slot}" = a || test "${lsys_slot}" = b; then
	if test "${lsys_tries}" = 0 || test "${lsys_tries}" = 1; then
		setenv lsys_go 1
	else
		echo "LampSystem: slot ${lsys_slot} not confirmed after ${lsys_tries} boots -> FreeBSD"
	fi
else
	echo "LampSystem: no valid lsstate/state -> FreeBSD"
fi
if test "${lsys_force}" = freebsd; then
	echo "LampSystem: lsys_force=freebsd"
	setenv lsys_go 0
fi
if test "${lsys_force}" = lampsystem; then
	if test "${lsys_slot}" = a || test "${lsys_slot}" = b; then
		echo "LampSystem: lsys_force=lampsystem: debug boot, not counted, no watchdog, not confirmed"
		setenv lsys_go 2
	fi
fi
if test "${lsys_go}" = 1; then
	setexpr lsys_tries ${lsys_tries} + 1
	env export -t -s 0x40 ${lsys_st} lsys_slot lsys_tries
	if fatwrite ${devtype} ${devnum}:${distro_bootpart} ${lsys_st} lsstate/state 0x40; then
		echo "LampSystem: slot ${lsys_slot}, boot ${lsys_tries} of 2 before FreeBSD takes over"
	else
		echo "!!! LampSystem: cannot write lsstate/state (no boot counter) -> FreeBSD"
		setenv lsys_go 0
	fi
fi
if test "${lsys_go}" != 0; then
	if load ${devtype} ${devnum}:${distro_bootpart} ${lsys_fit} lampsystem/slot-${lsys_slot}.itb; then
		if test "${lsys_go}" = 2; then
			setenv bootargs "${lsys_cmdline}"
			echo "LampSystem: bootargs ${bootargs}"
			bootm ${lsys_fit}
		else
			setenv bootargs "lampinit.slot=${lsys_slot} lampinit.slot_try=${lsys_tries} ${lsys_cmdline}"
			echo "LampSystem: bootargs ${bootargs}"
			if wdt dev watchdog@13070000 && wdt start 120000; then
				bootm ${lsys_fit}
				wdt stop
			else
				echo "!!! LampSystem: watchdog not armed: not booting an unguarded slot"
			fi
		fi
		echo "!!! LampSystem: slot ${lsys_slot} did not boot -> FreeBSD"
	else
		echo "!!! LampSystem: lampsystem/slot-${lsys_slot}.itb missing -> FreeBSD"
	fi
fi
echo "== FreeBSD"
setenv bootargs
wdt dev watchdog@13070000
wdt stop
if load ${devtype} ${devnum}:${distro_bootpart} ${kernel_addr_r} lampsystem/freebsd.efi; then
	bootefi ${kernel_addr_r} ${fdtcontroladdr}
fi
if load ${devtype} ${devnum}:${distro_bootpart} ${kernel_addr_r} lsfb/loader.efi; then
	bootefi ${kernel_addr_r} ${fdtcontroladdr}
fi
if load ${devtype} ${devnum}:${distro_bootpart} ${kernel_addr_r} EFI/BOOT/bootriscv64.efi.orig; then
	bootefi ${kernel_addr_r} ${fdtcontroladdr}
fi
echo "!!! no FreeBSD loader started: U-Boot prompt; recovery: mark1/lampsystem/install.md"
# @SCR-END@
# @DEV-END@
