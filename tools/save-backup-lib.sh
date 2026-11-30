# save-backup-lib.sh: the shared core of the rolling save-backup tools (stardew-save-backup, retroarch-save-backup).
# Sourced, never run: lives next to them in ~/.local/bin (tools/ in the repo).
#
# The caller sets before sourcing:  BK (backup root), KEEP (snapshots kept per machine/loc), LOG, SB_NAME (tool name:
# stamp/lock files ~/.cache/$SB_NAME.*), and defines
#   probe MACHINE                 prints "loc<TAB>path" per folder to back up, then RUNNING=0|1; optional
#                                 "WARN<TAB>text" lines (shown and logged, kept in <machine>/.probe-warnings for --debt)
#   sb_summary NEWDIR             (optional) a few words about a new snapshot, e.g. "3 farms"
#   sb_after_snapshot M LOC PREV NEW   (optional) runs after a new snapshot (PREV = previous snapshot dir or "")
#
# Layout: $BK/<machine>/<loc>/<YYYY-MM-DD_HHMMSS>/ = a copy of that folder; <loc>/latest -> newest. A new snapshot is
# made only when something changed since the newest one; unchanged files are hard links into the previous snapshot,
# files are read-only (F444). The newest KEEP per machine/loc are kept. $BK/<machine>/.last-check = "ok|none EPOCH".
# History: 2026-11-30 split out of stardew-save-backup when retroarch-save-backup needed the same thing (two-ants).

RSH="ssh -o BatchMode=yes -o ConnectTimeout=5"
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=5)
DECKS_FILE=${DECKS_FILE:-~/.config/duo-arena/decks}
GAMECHECK=${GAMECHECK:-$(dirname "$(realpath "$0")")/deck-game-check}
mkdir -p "$BK" ~/.cache
say() { echo "$(date '+%F %T') $*" | tee -a "$LOG"; }

# on MACHINE run stdin as a bash script ("tv" = here)
on() { local m="$1"; shift; if [ "$m" = tv ]; then bash -s -- "$@"; else "${SSH[@]}" "$m" "bash -s -- $(printf '%q ' "$@")"; fi; }
# rsync source/target spelling for a path on MACHINE
rpath() { if [ "$1" = tv ]; then printf '%s' "$2"; else printf '%s:%s' "$1" "$2"; fi; }
# machines to back up: the arguments, or tv + every Deck in DECKS_FILE
machines() { if [ $# -gt 0 ]; then printf '%s\n' "$@"; else echo tv; grep -v '^\s*\(#\|$\)' "$DECKS_FILE" 2>/dev/null; fi; }
# the probe script prefix: deck-game-check's deck_game function, so "is a game running" is one rule everywhere
gamecheck_src() { [ -r "$GAMECHECK" ] && cat "$GAMECHECK"; }

# snapshot_one MACHINE LOC SRC_SPEC: new snapshot if SRC differs from LOC/latest. Prints what it did.
snapshot_one() {
  local m="$1" loc="$2" src="$3" dir="$BK/$1/$2" ts new changed latest extra
  mkdir -p "$dir"
  latest=$(readlink -f "$dir/latest" 2>/dev/null); [ -d "$latest" ] || latest=
  if [ -n "$latest" ]; then
    changed=$(rsync -rtn -i -s --delete -e "$RSH" "$src/" "$latest/" 2>&1) || { echo "$m/$loc: compare failed: ${changed:0:200}"; return 1; }
    [ -z "$changed" ] && { echo "$m/$loc: unchanged since $(basename "$latest")"; return 0; }
  fi
  ts=$(date +%F_%H%M%S); new="$dir/$ts"
  rm -rf "$new.tmp"
  rsync -rt -s --chmod=D755,F444 ${latest:+--link-dest="$latest"} -e "$RSH" "$src/" "$new.tmp/" 2>"$dir/.rsync.err" \
    || { echo "$m/$loc: copy failed: $(head -c 300 "$dir/.rsync.err")"; chmod -R u+w "$new.tmp" 2>/dev/null; rm -rf "$new.tmp"; return 1; }
  # verify: the copy must equal the source now (a save written during the copy -> try again next run)
  changed=$(rsync -rtn -i -s --delete -e "$RSH" "$src/" "$new.tmp/" 2>&1)
  if [ -n "$changed" ]; then echo "$m/$loc: saves changed during the copy - discarded, next run tries again"; chmod -R u+w "$new.tmp"; rm -rf "$new.tmp"; return 1; fi
  mv "$new.tmp" "$new" && ln -sfn "$ts" "$dir/latest"
  type sb_summary >/dev/null 2>&1 && extra="$(sb_summary "$new"), "
  echo "$m/$loc: new snapshot $ts (${extra}$(du -sh "$new" | cut -f1) of which new: $(find "$new" -type f -links 1 | wc -l) files)"
  type sb_after_snapshot >/dev/null 2>&1 && sb_after_snapshot "$m" "$loc" "$latest" "$new"
  # prune: newest KEEP stay
  local old; for old in $(ls -1d "$dir"/20??-??-??_?????? 2>/dev/null | sort | head -n -"$KEEP"); do chmod -R u+w "$old"; rm -rf "$old"; echo "$m/$loc: pruned $(basename "$old")"; done
}

# backup_machine MACHINE [WHAT]: probe, refuse while the game runs, snapshot every loc. WHAT names the game in messages.
backup_machine() {
  local m="$1" what="${2:-the game}" p st=ok any=0 out
  p=$(probe "$m" 2>/dev/null) || { echo "$m: offline - next run"; return 1; }
  mkdir -p "$BK/$m"; echo "$p" | awk -F'\t' '$1 == "WARN" {print $2}' > "$BK/$m/.probe-warnings"   # for --debt
  while read -r w; do echo "$m: WARNING $w"; done < "$BK/$m/.probe-warnings"
  if echo "$p" | grep -q '^RUNNING=1'; then echo "$m: $what is running - backed up after it closes"; return 1; fi
  while IFS=$'\t' read -r loc path; do
    [ -n "$path" ] || continue; any=1
    out=$(snapshot_one "$m" "$loc" "$(rpath "$m" "$path")") || st=fail
    echo "$out"
  done < <(echo "$p" | grep -v -e '^RUNNING=' -e '^WARN'$'\t')
  mkdir -p "$BK/$m"
  if [ $any = 0 ]; then echo "none $(date +%s)" > "$BK/$m/.last-check"; echo "$m: no $what saves on this machine"
  elif [ $st = ok ]; then echo "ok $(date +%s)" > "$BK/$m/.last-check"; else return 1; fi
}

# last_check_debt KIND TOOL WHAT: dev.debt lines for machines never / not lately backed up
last_check_debt() {
  local kind="$1" tool="$2" what="$3" m lc now; now=$(date +%s)
  for m in $(machines); do
    lc=$(cat "$BK/$m/.last-check" 2>/dev/null)
    if [ -z "$lc" ]; then echo "$kind|$m: its $what saves have never been backed up (offline every time so far?)|$tool $m (duo-catch-up retries hourly)"
    elif [ "${lc%% *}" = ok ] && [ $(( (now - ${lc##* }) / 86400 )) -ge 3 ]; then echo "$kind|$m: $what saves last backed up $(( (now - ${lc##* }) / 86400 )) days ago|is $m online? $tool $m"; fi
  done
}

# list_snapshots MACHINE...: per loc the snapshot count, the newest 5, and (sb_list_items DIR) what the newest holds
list_snapshots() {
  local m d
  for m in $(machines "$@"); do
    for d in "$BK/$m"/*/; do [ -d "$d" ] || continue
      echo "== $m/$(basename "$d"): $(ls -1d "$d"20* 2>/dev/null | wc -l) snapshots, newest $(readlink "$d/latest")"
      ls -1d "$d"20* 2>/dev/null | tail -5 | sed 's|.*/|   |'
      type sb_list_items >/dev/null 2>&1 && sb_list_items "$d/latest" | sed 's|^|   |'
    done
  done
}

# put_back MACHINE FROM DEST ASIDE_DIR: copy FROM (a snapshot file or folder, local) to DEST on MACHINE, writable.
# Whatever is at DEST first moves to ~/ASIDE_DIR/<name>-<ts> on the machine (ASIDE_DIR relative to that machine's
# home, e.g. .cache/retroarch-restore-aside) - never deleted. The caller has already
# checked the game is not running and taken a fresh snapshot.
put_back() {
  local m="$1" from="$2" dest="$3" aside="$4" ts; ts=$(date +%F_%H%M%S)
  on "$m" "$dest" "$aside" "$ts" <<'EOF' || { echo "could not move the current copy aside"; return 1; }
[ -e "$1" ] || { mkdir -p "$(dirname "$1")"; exit 0; }
a="$HOME/$2"; mkdir -p "$a" && mv "$1" "$a/$(basename "$1")-$3" && echo "old copy kept at ~/$2/$(basename "$1")-$3"
EOF
  if [ -d "$from" ]; then rsync -rt -s --chmod=Du+rwx,Fu+rw -e "$RSH" "$from/" "$(rpath "$m" "$dest")/" || { echo "copy failed"; return 1; }
  else rsync -t -s --chmod=Fu+rw -e "$RSH" "$from" "$(rpath "$m" "$dest")" || { echo "copy failed"; return 1; }; fi
}

# run_backups [--if-due MIN] [MACHINE...] [-- WHAT]: the normal (hourly) run, one at a time
run_backups() {
  local what=${SB_WHAT:-the game} st=~/.cache/$SB_NAME.stamp rc=0 m
  if [ "$1" = --if-due ]; then
    [ -n "$(find "$st" -mmin -"$2" 2>/dev/null)" ] && return 0
    touch "$st"; shift 2
  fi
  exec 9>~/.cache/$SB_NAME.lock; flock -n 9 || { echo "another $SB_NAME is running"; return 0; }
  for m in $(machines "$@"); do backup_machine "$m" "$what" 2>&1 | while read -r l; do say "$l"; done; [ "${PIPESTATUS[0]}" = 0 ] || rc=1; done
  return $rc
}
