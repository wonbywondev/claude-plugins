#!/usr/bin/env bash
# skill-manager — shared helpers (paths, enumeration, guards)

# ─── Path resolution (env-var override, portable defaults) ───
sm_skills_repo() { echo "${SKILLS_REPO:-$HOME/dev/agent/skills}"; }
sm_global_dir()  { echo "${GLOBAL_SKILLS_DIR:-$HOME/.claude/skills}"; }
# State dir: explicit override > Claude Code's per-plugin data dir (runtime standard) > standard fallback.
sm_home()        { echo "${SKILL_MANAGER_HOME:-${CLAUDE_PLUGIN_DATA:-$HOME/.claude/plugins/data/skill-manager-wonbywondev-plugins}}"; }

# ─── Skill enumeration ───
# Emit skill DIR paths in a repo (single source for list/catalog/recommend):
#   flat:      <repo>/<skill>/SKILL.md                 → that dir
#   group:     <repo>/<group>/<skill>/SKILL.md         → each leaf dir (group has no SKILL.md)
#   cohesive:  <repo>/<bundle>/SKILL.md (+ children)   → the bundle dir only (do NOT descend; gstack)
# Resolvable SKILL.md only ([ -f ] follows symlinks → dangling excluded). zsh-safe (find, not globs).
_sm_skill_dirs() {
  local repo="${1:-$(sm_skills_repo)}"
  [ -d "$repo" ] || return 0
  local d sub children subs
  children="$(find -L "$repo" -mindepth 1 -maxdepth 1 -type d 2>/dev/null)"
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    if [ -f "$d/SKILL.md" ]; then
      printf '%s\n' "$d"                  # flat or cohesive bundle → do not descend
    else
      subs="$(find -L "$d" -mindepth 1 -maxdepth 1 -type d 2>/dev/null)"
      while IFS= read -r sub; do
        [ -n "$sub" ] || continue
        [ -f "$sub/SKILL.md" ] && printf '%s\n' "$sub"
      done <<EOF
$subs
EOF
    fi
  done <<EOF
$children
EOF
}

# List installable skill leaf names (sorted).
sm_list_skills() {
  _sm_skill_dirs "${1:-}" | while IFS= read -r d; do [ -n "$d" ] && basename "$d"; done | sort
}

# Known skill names for lint existence-check (WIDER than sm_list_skills, lint-only).
# _sm_skill_dirs sees only the central repo, so plugin skills (claude-plugins/plugins/*/skills/*)
# and global/Orca symlinks (~/.claude/skills/*) get false missing: flags in routing lint.
# Union three real sources so ROUTING.md backticked names resolve. Do NOT use for acquire/recommend
# (those must only offer the central repo). Plugin root = parent of this plugin's CLAUDE_PLUGIN_ROOT,
# overridable via SC_PLUGIN_SKILLS_ROOT (tests).
_sm_lint_known_names() {
  local repo="${1:-$(sm_skills_repo)}" proot
  {
    sm_list_skills "$repo"                                  # central repo (agent/skills)
    ls -1 "$(sm_global_dir)" 2>/dev/null                   # ~/.claude/skills (global + Orca symlinks)
    proot="${SC_PLUGIN_SKILLS_ROOT:-}"
    [ -z "$proot" ] && [ -n "${CLAUDE_PLUGIN_ROOT:-}" ] && proot="$(dirname "$CLAUDE_PLUGIN_ROOT")"
    if [ -n "$proot" ] && [ -d "$proot" ]; then            # local plugins: */skills/<skill>/SKILL.md
      find -L "$proot" -maxdepth 4 -name SKILL.md -path '*/skills/*' 2>/dev/null \
        | while IFS= read -r f; do basename "$(dirname "$f")"; done
    fi
  } | sort -u
}

# ─── Logging / guards ───
sm_log() { echo "[skill-manager] $*" >&2; }
sm_die() { echo "[skill-manager] ERROR: $*" >&2; return 1; }
