# AcmeFrag message catalogue: English. Read by lib/i18n.sh with the same
# KEY=value line reader as the configuration (kv_parse_line); never sourced.
# Catalogue des messages d'AcmeFrag : anglais. Lu par lib/i18n.sh avec le même
# lecteur de lignes CLE=valeur que la configuration (kv_parse_line) ; jamais sourcé.
#
# Rules / Règles:
#  - one key per line, [a-z0-9_] (no dot: kv_parse_line does not accept one);
#  - printf format: only %s, %d and %%; the same marks in the same order as in
#    fr.msg (test catalogs_have_same_keys);
#  - leading and trailing spaces of a value are lost: the indentation and the
#    space after the ":" of a prompt are added by the code;
#  - a value does not start and end with the same quote character.
#
# The three bilan_* messages are deliberately in French here too: the final
# "BILAN SANTÉ: ..." line of --health is read by external wrappers and must not
# depend on the language. / Les trois messages bilan_* sont volontairement en
# français ici aussi : la ligne finale « BILAN SANTÉ : … » de --health est lue
# par des enveloppes externes et ne dépend pas de la langue.

# --- Help
help_title=ACMEFRAG v%s — Smart XFS + EXT4 defragmenter

# --- Command line
err_need_uint=%s expects an integer (got: '%s')
err_need_choice=%s expects one of: %s (got: '%s')
err_config_needs_file=--config expects a file
err_help_missing=Help file not found: %s
err_unknown_option=Unknown option: %s (see --help)
err_n_is_dry_run="-n" now means --dry-run; to limit to %s files, use -t %s
err_one_target=Only one target directory is accepted (%s, %s)
err_q_v_exclusive=-q and -v are mutually exclusive
err_json_interactive=JSON output is not interactive: use --auto, --dry-run or --health (not --interactive)
err_extra_args=Unexpected extra arguments: %s
err_no_target=No target: pass a DIRECTORY or set DEFAULT_TARGET in the configuration (see --help)
warn_default_target_unavailable=Default target unavailable: %s
err_cfg_invalid=Invalid configuration
print_config_note=Note: this is the view of the current account. As root, the user file may be skipped (not trusted) and /etc/acmefrag/acmefrag.conf (mode 0600) is only readable by root: run "sudo acmefrag --print-config" to see what root will apply.
warn_health_ignored=Ignored with --health (read-only):%s

# --- Trust, state, lock, log
untrusted_why=does not belong to a trusted account (root, or the sudo user if AcmeFrag belongs to them), is a symbolic link or can be modified by another account
err_refused_untrusted=Refused: %s %s (see docs/acmefrag.md, "Security").
state_home_missing=home directory of %s not found
state_not_used=%s not used: %s %s
state_fatal=/var/log %s ; /var/lib %s
state_refused=State directory refused: %s.
state_fallback=state directory: falling back to %s (%s)
reports_old_unused=%s is no longer used (reports are in %s); its old files are neither migrated nor deleted
health_old_unused=%s is no longer read: the health history is now in %s (the guard starts from scratch; move the .tsv files there to keep it)
err_state_unknown=State directory undetermined (HOME missing?): set XDG_STATE_HOME or REPORT_DIR.
err_dir_refused=Directory refused: %s %s.
err_need_root_no_sudo=Root privileges required (sudo not found).
err_no_flock=flock not found (util-linux package).
err_lock_refused=Lock refused (symbolic link or special file): %s
err_lock_unreadable=Cannot open the lock: %s
err_locked=Another AcmeFrag instance is running.
err_log_refused_link=Log refused (symbolic link or special file): %s
err_log_refused_untrusted=Log refused: %s %s.
err_missing_tools=Required tool(s) missing: %s (packages util-linux, e2fsprogs, coreutils).
err_unexpected=Unexpected error at line %s (code %s): %s
log_note=Log: %s
log_note_none=log unavailable
warn_log_unavailable=Log unavailable (%s: %s); the run continues without a log.
log_err_write=write error
log_err_rotate=rotation failed
log_err_write2=cannot write
out_why_fmt=Why: %s
out_todo_fmt=To do: %s

# --- Configuration
err_cfg_bool=%s: %s must be true, false, yes, no, 1 or 0 (value: '%s')
where_cli=command-line option
where_env=environment variable %s
warn_cfg_bad_line=%s:%s: line ignored (expected KEY=value)
warn_cfg_unknown_key=%s:%s: unknown key ignored: %s
err_cfg_missing=Configuration file not found or unreadable: %s
warn_cfg_user_untrusted=%s ignored: it is not trusted (owner other than root, or than the sudo user who owns AcmeFrag; or a link; or modifiable by another account)
err_legacy_dry_run=%s is not read from the environment: use -n or --dry-run (refused, so that a requested simulation does not become a real run)
err_legacy_dry_run_file=%s sets DRY_RUN, which is no longer read: use -n or --dry-run, and move the other settings (KEY=value lines) to %s (refused, so that a requested simulation does not become a real run)
err_cfg_dry_run_key=%s: DRY_RUN is no longer a setting: use -n or --dry-run (refused, so that a requested simulation does not become a real run)
err_cfg_list_format=%s: %s is a space-separated list, not a bash array (example: SCAN_EXCLUDES=*.tmp *.part): remove the parentheses and the quotes
warn_cfg_legacy_env=Unprefixed environment variables are no longer read (old name -> replacement): %s
warn_cfg_env_unread=These environment variables are not read, they are not settings (name -> replacement): %s
warn_cfg_legacy_etc=%s is no longer read: move its settings (KEY=value lines) to %s
warn_cfg_localconf=%s is no longer read: move its settings (KEY=value lines) to %s
err_cfg_uint=%s must be a non-negative integer (value: '%s')
err_cfg_min=%s must be >= %s
err_cfg_range=%s must be between %s and %s
err_cfg_io_class=%s must be 2 or 3
err_cfg_report_dir=REPORT_DIR must be an absolute path (value: '%s')
err_cfg_bool_value=%s must be true or false (value: '%s')

# --- Run
banner=AcmeFrag v%s — %s — %s
banner_dry_run=AcmeFrag v%s — %s — %s — dry run
detail_threshold=Threshold: %s MB/extent
detail_threshold_off=Threshold: disabled
detail_dryrun_qos=Dry run: %s · QoS: %s
qos_on=nice %s + ionice -c%s
qos_off=disabled
qos_on_cpu=nice %s (no ionice)
qos_not_applied=not applied (nice %s, I/O class %s)
step_security=Safety checks
detail_auto_mode=Automatic mode: first %s eligible files
err_monitor_stop=Run stopped by the monitor (critical threshold reached).
todo_monitor_stop=Let the disk cool down or check its health (--health), then run again.
verdict_monitor_stop=Stopped by the monitor. %s
verdict_done_dry=Done (dry run): %s simulated, %s skipped, %s failed. %s
verdict_done=Done: %s defragmented, %s no gain, %s skipped, %s failed. %s
verdict_partial=Done with failures: %s defragmented, %s no gain, %s simulated, %s failed. %s
verdict_failed=Failed: %s file(s) failed, none processed. %s
verdict_failed_code=Failed (code %s). %s
verdict_interrupted=Interrupted. %s

# --- Safety checks
err_dir_missing=The directory %s does not exist.
todo_dir_missing=Check the path (or the disk mount).
ok_fs=Filesystem: %s (%s mounted on %s)
fs_unknown=unknown
err_fs_unsupported=Filesystem '%s' not supported
todo_fs_unsupported=Target an XFS or EXT4 directory.
why_fs_supported=supported: %s
warn_root_fs_allowed=The target is on the root filesystem (allowed by ALLOW_ROOT_FS).
err_root_fs=%s is on the root filesystem: refused.
todo_root_fs=Mount the disk, or allow the root filesystem with ALLOW_ROOT_FS.
why_root_fs=the disk may not be mounted
err_ro=%s is mounted read-only.
todo_ro=Remount it read-write (mount -o remount,rw).
err_probe_timeout=%s did not answer within %s s: safety checks cannot be completed, refused.
todo_probe_timeout=Try again; if it persists, check the mount (blocked device?) or raise TIMEOUT_FINDMNT.
why_probe_timeout=without that answer, the safety of the target cannot be established
ok_hdd=Mechanical disk (HDD): defragmentation is useful
warn_ssd=The disk is an SSD/NVMe: defragmentation wears the flash memory for no gain.
warn_disk_unknown=Disk type unknown: possibly an SSD.
warn_ssd_forced=Forced by --force-ssd / ALLOW_SSD_DEFRAG: at your own risk.
err_ssd_refused=Defragmentation refused to protect a possible SSD
todo_ssd=Use --force-ssd to override (not recommended).
why_ssd=it wears flash memory for no gain
err_tools_missing=Missing tools: %s
todo_tools_missing=Install xfsprogs, e2fsprogs and util-linux (sudo apt install xfsprogs e2fsprogs util-linux).
ok_tools=Required tools present
warn_optional_missing=Optional tool missing: %s
ok_all_checks=All checks passed
menu_mounts_found=📦 XFS/EXT4 mounts found:
menu_no_mounts=⚠️  No XFS/EXT4 mount found outside the root.
menu_enter_path=C. Enter a path
prompt_choice=🔍 Your choice:
prompt_path=Path >
err_path_missing=Path not found: %s
err_bad_choice=Invalid choice

# --- Monitor
smart_unavailable=SMART unavailable on %s (smartmontools missing or external enclosure not supported)
ok_monitor_started=Monitoring active on %s (reading every %ss)
log_monitor_alerts=monitor: alerts %s
log_cmd_timeout=%s gave no answer after %s s: interrupted
log_monitor_smart_skipped=monitor: %s SMART reading(s) skipped (timeout)
warn_monitor_smart_timeout=SMART gave no answer after %s s: reading skipped, monitoring continues (next try in %s s)
monitor_status=monitor: bad_sectors=%s bad_drift=+%s disk_temp=%s system_temp=%s alerts=%s

# --- Scan
log_filefrag=filefrag: %s
detail_filefrag_errors=filefrag: %s error message(s) (unreadable files, or files that vanished during the scan)
title_scan=Fragmentation scan (%s) of: %s
detail_scan_slow=May take several minutes depending on the number of files…
warn_scan_find=The scan met errors (find exit code %s): the list of files may be incomplete.
detail_link_seen=%s: already handled via %s
warn_link_dir_outside=LINK_DIRS: entry outside the target, ignored: %s
debug_link_dir_missing=LINK_DIRS: entry does not exist, ignored: %s
detail_link_dirs=Link directories in the target: %s; their names are measured last
detail_multi_names=Multi-name files: %s (%s shared) · links skipped: %s
detail_report=Report: %s
step_scan=Scan: %s fragmented file(s) out of %s scanned
detail_clean_reports=Removing reports older than %s days

# --- Defragmentation
file_line=%s: %s
file_vanished=Gone since the scan
file_outside=Outside the target, or a symbolic link
file_recent=Modified %s min ago (still being written?)
file_no_space=Not enough free space (%s needed)
file_simulated=[DRY RUN] %s (%s extents)
log_tool_output=%s: %s
log_tool_failed=%s (code %s): %s
file_stopped=Stopped by the monitor: %s
file_gain=%s → %s extents (-%s)
file_nogain=No gain possible (%s extents)
file_failed=Failed (code %s): %s
file_no_message=no message
step_defrag_none=Defragmentation: no eligible file
defrag_head=Defragmentation:
defrag_part_simulated=%s simulated
defrag_part_ok=%s defragmented
defrag_part_already=%s no gain
defrag_part_skipped=%s skipped
defrag_part_failed=%s failed
defrag_hidden=(%s failure(s) not shown: see the log)
err_monitor_requested_stop=Stop requested by the monitor: %s
err_monitor_requested_stop_short=Stop requested by the monitor
warn_number_ignored=Number ignored: %s
warn_number_out=Number not in the ranking: %s
info_global_sim=[DRY RUN] xfs_fsr -t %s -v %s
info_global_start=Global xfs_fsr on %s (max duration %ss, Ctrl+C to stop)
detail_global_output=global xfs_fsr: %s
info_global_result=global xfs_fsr: %d defragmented, %d already optimal
err_global_stopped=Global xfs_fsr stopped by the monitor: %s
err_global_failed=Global xfs_fsr failed (code %s)

# --- Display
top_title=TOP %s MOST FRAGMENTED FILES (extents, then size)
top_note=NO* = average extent >= %s MB: skipped (-s 0 to process everything)
top_col_rank=#
top_col_extents=EXTENTS
top_col_size=SIZE
top_col_eligible=ELIGIBLE
top_col_name=FILE NAME
top_yes=YES
top_no=NO*
top_none=No fragmented file
elig_off=Eligible files: %s / %s (smart filter disabled)
elig_on=Eligible files: %s / %s (threshold %s MB/extent)
elig_others=The other %s are already contiguous enough.
elig_space=Space used by fragmented files: %s (counted once per inode)
title_free=Free space health (%s)
free_line_excellent=Free space: %s%% used on %s, free areas ~ %s MB: excellent (healthy and contiguous)
free_line_ok=Free space: %s%% used on %s, free areas ~ %s MB: fair (slightly fragmented)
free_line_bad=Free space: %s%% used on %s, free areas ~ %s MB: critical (heavily fragmented, defragmentation will often fail)
free_line_unknown=Free space: %s%% used on %s: free-area analysis unavailable (xfs_db / e2freefrag missing or unreadable)
warn_free_timeout=%s gave no answer after %s s: free-area analysis unavailable
warn_disk_full=Disk more than 90 %% full: xfs_fsr/e4defrag will lack contiguous space.
title_summary=SESSION SUMMARY
sum_ok=[OK]        Defragmented           : %s
sum_already=[ALREADY]   No gain possible       : %s
sum_skipped=[SKIPPED]   Filter / recent / etc. : %s
sum_failed=[FAILED]    Failures               : %s
sum_links=[LINKS]     Names skipped (inode)  : %s
sum_simulated=[SIMULATED] Dry run                : %s

# --- Interactive menu
err_bad_value=Invalid value (integer >= %s expected)
ask_min_extents=Minimum number of extents
err_monitor_generic=Monitor: %s
menu_title_on=MAINTENANCE MENU — dry run: ON
menu_title_off=MAINTENANCE MENU — dry run: OFF
menu_1=1) Defragment the first %s eligible files
menu_2=2) Defragment all files above an extent threshold
menu_3=3) Pick files from the ranking
menu_4=4) Show the ranking (TOP 20)
menu_5=5) Scan again
menu_6=6) Free space status
menu_7=7) Global disk defragmentation (xfs_fsr, max %ss)
menu_d=d) Toggle dry-run mode
menu_q=q) Quit
prompt_menu=Your choice:
prompt_numbers=Numbers separated by spaces (e.g. 1 3 5):
prompt_confirm_global=Confirm global defragmentation? (y/N):
warn_dryrun_off=Dry-run OFF: files will be modified
err_dryrun_kept=Dry-run kept on (use --force-health to override)
ok_dryrun_on=Dry-run ON: operations are simulated
info_bye=Goodbye!

# --- Disk health
hl_1=Raw read errors (1)
hl_5=Reallocated sectors (5)
hl_9=Power-on hours (9)
hl_187=Uncorrected errors (187)
hl_188=Command timeouts (188)
hl_194=Temperature °C (194, else 190)
hl_196=Reallocation events (196)
hl_197=Pending sectors (197)
hl_198=Uncorrectable sectors (198)
hl_199=CRC errors, cable or enclosure (199)
hl_ata=Logged ATA errors
warn_alert=ALERT: %s
health_passed=SMART status: PASSED
health_passed_prev=SMART status: PASSED (previous: %s)
health_na=SMART status unavailable
health_known=SMART status: %s (known, already reported)
health_change=SMART status: %s → %s
health_first=first measurement
fmt_delta=%s: %s → %s
fmt_value=%s: %s
health_temp_alert=Temperature %s °C above the threshold (%s °C)
hu_standby=%s in standby: measurement postponed (disk not woken up)
hu_smart_timeout=%s: SMART gave no answer after %s s: measurement impossible
hu_mount_timeout=%s: the mount gave no answer after %s s: measurement impossible
hu_device_unknown=%s: disk behind the mount not found: measurement impossible
hu_history_link=History refused (symbolic link): %s
hu_history_unwritable=history not writable: %s
hu_target_missing=target %s missing or disk not mounted
title_health=Disk health %s (SMART, read-only)
health_banner=AcmeFrag v%s — disk health — %s
warn_serial_unreadable=Serial number unreadable: measurement without history
info_serial=Serial no.: %s · history: %s
detail_history_file=History file: %s
warn_history_not_written=History not written: %s
bilan_unavailable=BILAN SANTÉ : mesure impossible : %s
bilan_alerts=BILAN SANTÉ : %s
bilan_ok=BILAN SANTÉ : aucune nouvelle dégradation (bilan %s)
warn_standby_unchecked=%s in standby: health not checked (dry run, disk not woken up)
warn_smart_unverifiable=SMART health of %s cannot be checked: continuing
ok_health=SMART health of %s: status %s, reallocated %s, pending %s, ATA errors %s (within thresholds)
alert_bad_health_dry=Disk in poor health (%s): dry run only, continuing
alert_bad_health_forced=Disk in poor health (%s): forced by --force-health
err_defrag_refused=Defragmentation refused: %s
todo_defrag_refused=Back this disk up rather than writing to it heavily (use --force-health to override).
why_defrag_refused=disk in poor health
hr_verdict=SMART status %s
hr_past=SMART status %s recorded on %s
hr_pending=%s pending sector(s)
hr_realloc=%s reallocated sectors (threshold %s)
hr_rise=reallocated sectors %s → %s (last %s days)
