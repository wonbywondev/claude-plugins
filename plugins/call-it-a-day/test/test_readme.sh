# cad_readme_stale <project_dir> → stale | fresh | none | bad-path
# 완화판 계약(2026-08-28): README가 소스 최신 변경보다 뒤처져도
# 간격 ≥7일 또는 그 사이 커밋 ≥10일 때만 stale (mtime 단순비교는 오탐 과다).

RP="$(mktemp -d)"
assert_eq "readme: 경로 없음 → bad-path" "bad-path" "$(cad_readme_stale "$RP/nope")"
assert_eq "readme: README 없음 → none" "none" "$(cad_readme_stale "$RP")"

printf 'readme\n' > "$RP/README.md"; printf 'code\n' > "$RP/src.py"
touch -t 202606101000 "$RP/README.md"; touch -t 202606100900 "$RP/src.py"
assert_eq "readme: README가 최신 → fresh" "fresh" "$(cad_readme_stale "$RP")"

touch -t 202606100900 "$RP/README.md"; touch -t 202606101000 "$RP/src.py"
assert_eq "readme: 뒤처짐 1시간(비git, <7일) → fresh" "fresh" "$(cad_readme_stale "$RP")"

touch -t 202606010900 "$RP/README.md"; touch -t 202606100900 "$RP/src.py"
assert_eq "readme: 뒤처짐 9일(비git, ≥7일) → stale" "stale" "$(cad_readme_stale "$RP")"
rm -rf "$RP"

# git 프로젝트: 간격 <7일이어도 README mtime 이후 커밋 ≥10이면 stale
RG="$(mktemp -d)"
git -C "$RG" init -q
printf 'readme\n' > "$RG/README.md"; printf 'c0\n' > "$RG/app.rb"
git -C "$RG" add -A >/dev/null 2>&1
git -C "$RG" -c user.email=t@t.io -c user.name=t commit -qm init >/dev/null 2>&1
for i in 1 2 3 4 5 6 7 8 9 10; do
  printf 'c%s\n' "$i" > "$RG/app.rb"
  git -C "$RG" add -A >/dev/null 2>&1
  git -C "$RG" -c user.email=t@t.io -c user.name=t commit -qm "c$i" >/dev/null 2>&1
done
# README mtime을 어제로(간격 1일 <7일), 소스는 지금 — 커밋 10개가 그 사이에 있음
touch -t "$(date -v-1d '+%Y%m%d%H%M' 2>/dev/null || date -d yesterday '+%Y%m%d%H%M')" "$RG/README.md"
assert_eq "readme: 간격<7일이지만 커밋≥10 → stale" "stale" "$(cad_readme_stale "$RG")"
rm -rf "$RG"

# --- 게이트 e2e: readme stale은 비차단 안내, compass stale과 겹치면 reason에 병기 ---
GE="$(mktemp -d)"
mkdir -p "$GE/compass"
printf 'r\n' > "$GE/README.md"; printf 'c\n' > "$GE/src.py"
touch -t 202606010900 "$GE/README.md"; touch -t 202606100900 "$GE/src.py"   # readme 9일 뒤처짐
touch -t 202606110000 "$GE/compass/context.md"                               # compass는 fresh
OUT=$(printf '{"stop_hook_active":false,"cwd":"%s","transcript_path":"/nonexistent"}' "$GE" | bash "$PLUGIN_DIR/hooks/compass-gate.sh")
assert_contains "gate e2e: readme stale → 안내 출력" "[readme]" "$OUT"
assert_eq "gate e2e: readme만 stale → 비차단" "" "$(printf '%s' "$OUT" | jq -r '.decision // empty')"
touch -t 202606090000 "$GE/compass/context.md"                               # compass도 stale
OUT2=$(printf '{"stop_hook_active":false,"cwd":"%s","transcript_path":"/nonexistent"}' "$GE" | bash "$PLUGIN_DIR/hooks/compass-gate.sh")
assert_eq "gate e2e: compass stale → 차단 유지" "block" "$(printf '%s' "$OUT2" | jq -r '.decision // empty')"
assert_contains "gate e2e: 차단 reason에 readme 병기" "[readme]" "$(printf '%s' "$OUT2" | jq -r '.reason')"
rm -rf "$GE"
