#!/usr/bin/env bash
# call-it-a-day — shared helpers / paths. Sourced by hooks and tests. Do not execute.
# (Logic functions are added test-first; this file holds only paths/config.)

# State dir: explicit override > Claude Code's per-plugin data dir (runtime standard) > standard fallback.
CALL_IT_A_DAY_HOME="${CALL_IT_A_DAY_HOME:-${CLAUDE_PLUGIN_DATA:-$HOME/.claude/plugins/data/call-it-a-day-wonbywondev-plugins}}"
VAULT="${CALL_IT_A_DAY_VAULT:-$HOME/dev/wikis/wiki_claude}"
CAD_MARKERS_DIR="$CALL_IT_A_DAY_HOME/markers"

# Classify a user prompt: "morning" (day start), "wrap" (day end), or "none".
# Wrap requires a full phrase (not the bare word 마무리) to avoid false positives.
cad_classify() {
  local text="$1"
  case "$text" in
    *"좋은 아침"*) echo "morning"; return ;;
  esac
  case "$text" in
    *"마무리하자"*|*"하루 마무리"*|*"여기서 마무리"*) echo "wrap"; return ;;
  esac
  echo "none"
}

# Per-project day marker. Keyed by project path (default $PWD) so parallel
# projects/sessions each have an independent workday.
_cad_marker_path() { local p="${1:-$PWD}"; echo "$CAD_MARKERS_DIR/${p//\//%2F}"; }

cad_marker_active() { [ -f "$(_cad_marker_path "${1:-$PWD}")" ]; }

# Start a day for the project. Fresh → "started". Already active → "carryover" (kept).
cad_marker_start() {
  local proj="${1:-$PWD}" mp; mp="$(_cad_marker_path "$proj")"
  if [ -f "$mp" ]; then echo "carryover"; return 0; fi
  mkdir -p "$(dirname "$mp")"
  printf '%s\t%s\n' "$(date +%Y-%m-%dT%H:%M:%S)" "$proj" > "$mp"
  echo "started"
}

# Echo the recorded start timestamp for the project (empty if no active day).
cad_marker_started_at() { local mp; mp="$(_cad_marker_path "${1:-$PWD}")"; [ -f "$mp" ] && cut -f1 "$mp"; }

# End the project's day (remove its marker).
cad_marker_clear() { rm -f "$(_cad_marker_path "${1:-$PWD}")"; }

# mtime (epoch) of a file — macOS (BSD) then Linux (GNU) fallback.
_cad_mtime() { stat -f %m "$1" 2>/dev/null || stat -c %Y "$1" 2>/dev/null; }

# Source files whose mtime counts toward staleness (compass excluded).
# git repo → tracked files only, so .gitignore'd noise (log/, tmp/, build artifacts that a
#   runner touches every boot) is auto-excluded → kills the false-positive stale.
# non-git → find with an expanded noise-path denylist.
_cad_source_files() {
  local proj="$1"
  if git -C "$proj" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git -C "$proj" ls-files 2>/dev/null | grep -v '^compass/' | while IFS= read -r f; do
      printf '%s\n' "$proj/$f"
    done
  else
    find "$proj" -type f \
      -not -path "*/compass/*" -not -path "*/.git/*" -not -path "*/node_modules/*" \
      -not -path "*/log/*" -not -path "*/tmp/*" -not -path "*/.codegraph/*" \
      -not -path "*/coverage/*" -not -path "*/dist/*" -not -path "*/build/*" \
      -not -path "*/.next/*" -not -path "*/.cache/*" -not -path "*/vendor/*" 2>/dev/null
  fi
}

# Is a project's compass stale (any source file newer than newest compass/*.md)?
# → "stale" | "fresh" | "no-compass" | "bad-path". Ignores compass/, .git/, node_modules/.
# ⚠ mtime-based = catches *time* staleness only, NOT *semantic* staleness. It is also
#   self-defeating: touching any compass/*.md at round-end bumps its mtime → reports "fresh"
#   even if a section is semantically wrong. Use ONLY as a cheap hint; semantic re-sync is the
#   agent's re-read job (see compass-gate Stop hook). `proj` MUST be a real path, not a bare name.
# Is <dir> a *linked* worktree (not the main checkout)? Orca worktrees are real git worktrees,
# so this covers both raw `git worktree` and Orca's (~/orca/workspaces/...).
_cad_is_linked_worktree() {
  local proj="$1" common top
  common=$(git -C "$proj" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
  top=$(git -C "$proj" rev-parse --show-toplevel 2>/dev/null) || return 1
  [ -n "$common" ] && [ "$common" != "$top/.git" ]
}

cad_compass_stale() {
  local proj="$1" f m nc=0 ns=0
  [ -d "$proj" ] || { echo "bad-path"; return; }   # bare name / typo → not the same as no-compass
  # Linked worktree → skip the verdict entirely. Isolated trees hold provisional work that may be
  # discarded, and Orca's default ship path is push+PR, so reconciliation belongs to the main
  # checkout that receives the merge. Even when a setup hook symlinks compass/ in (to inherit the
  # design intent for *reading*), the gate must not fire here — that's the write-deferral policy.
  _cad_is_linked_worktree "$proj" && { echo "worktree"; return; }
  [ -d "$proj/compass" ] || { echo "no-compass"; return; }
  for f in "$proj"/compass/*.md; do
    [ -f "$f" ] || continue
    m=$(_cad_mtime "$f"); [ "${m:-0}" -gt "$nc" ] && nc=$m
  done
  [ "$nc" -eq 0 ] && { echo "no-compass"; return; }
  while IFS= read -r f; do
    m=$(_cad_mtime "$f"); [ "${m:-0}" -gt "$ns" ] && ns=$m
  done < <(_cad_source_files "$proj")
  if [ "$ns" -gt "$nc" ]; then echo "stale"; else echo "fresh"; fi
}

# cad_readme_stale <project_dir> → stale | fresh | none | bad-path
# 완화판(2026-08-28): 소스가 README.md보다 최신이어도, 간격 ≥7일 또는 README 이후 커밋 ≥10일 때만 stale.
# (compass와 달리 모든 코드 변경이 README를 낡게 만들지 않는다 — mtime 단순비교는 오탐 과다.)
cad_readme_stale() {
  local proj="$1" f m rmt ns=0 gap commits=0
  [ -d "$proj" ] || { echo "bad-path"; return; }
  [ -f "$proj/README.md" ] || { echo "none"; return; }
  rmt=$(_cad_mtime "$proj/README.md")
  while IFS= read -r f; do
    [ "$f" = "$proj/README.md" ] && continue
    m=$(_cad_mtime "$f"); [ "${m:-0}" -gt "$ns" ] && ns=$m
  done < <(_cad_source_files "$proj")
  [ "$ns" -le "${rmt:-0}" ] && { echo "fresh"; return; }
  gap=$(( ns - rmt ))
  if git -C "$proj" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    commits=$(git -C "$proj" rev-list --count HEAD --since="$(date -r "$rmt" '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" 2>/dev/null || echo 0)
  fi
  if [ "$gap" -ge 604800 ] || [ "${commits:-0}" -ge 10 ]; then echo "stale"; else echo "fresh"; fi
}
