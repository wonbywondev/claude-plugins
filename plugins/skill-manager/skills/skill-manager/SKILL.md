---
name: skill-manager
description: Use when the user wants to manage Agent Skills — install/add/acquire from a repo or path ("install skills from this repo", "이 repo로 스킬 설치해줘", "add this skill"), recommend skills that fit a project ("이 프로젝트에 맞는 스킬 추천", "what skills fit here"), or organize/dedup what they own ("스킬 관리", "스킬 정리"). Acquire: fetch candidates, curate a subset, dedup by purpose-digest, audit/rename, record provenance, flat-symlink to global/project. Recommend: catalog owned skills → match project need → activate. Token-frugal: lexical prefilter + LLM, no vectors; bodies read once at install.
---

# skill-manager

Acquire third-party Agent Skills into the central repo (`~/dev/agent/skills`) the right way: curated, deduped, provenance-tracked, flat-symlinked. Engine is **lexical prefilter + purpose-digest + LLM judgment** (no LEANN/vector DB). Mechanics live in the plugin compass; this is the runbook.

> Load helpers once: `source "${CLAUDE_PLUGIN_ROOT}/lib/common.sh"` then source the other `lib/*.sh`.
> Or just run `/skill-manager:add <repo|path>`.

## Pipeline

1. **fetch** — `sm_fetch_clone <repo|path> <staged>` then `sm_fetch_candidates <staged>` → TSV `rel⇥name⇥desc` (broken symlinks & nested refs excluded). No placement yet.
2. **select** — if multiple candidates, run `sm_select_filter "<tsv>" "$(sm_installed_tool_keywords)"` → per-candidate `keep|exclude(superseded|already-installed)|flag(tool-overlap)`. The tool-overlap keywords come from `lib/tools.map` filtered to *installed* CLIs (live discovery), so e.g. an `imagegen-*` candidate flags against an installed `pencil`. **Show the user the recommended subset and exclusions; let them confirm.** Single candidate → auto.
3. **digest** — for each confirmed skill, generate a **1-2 line purpose-digest** by reading the body ONCE: build the prompt with `sm_digest_prompt <skill.md> <name>`, then YOU write the digest text. This is the only time the body enters context.
4. **dedup (token-frugal)** —
   - Build the corpus with **`sm_dedup_corpus`** — *every owned skill* (catalog description) with registry purpose-digests overlaid where present. This compares the new skill against the **whole central repo (~400)**, not just the handful in the registry. One python pass.
   - `sm_prefilter "<new-digest>" "$(sm_dedup_corpus)" 8 0.08` → top-K candidates. **Empty → no duplicate, skip the LLM judge entirely.**
   - If candidates: compare the new digest against each candidate digest yourself (short text) → duplicate / similar / distinct. Only if digests are genuinely ambiguous, **spawn a subagent** to read the candidate + new bodies and return just a verdict (keeps main context clean).
   - Trigger collision: `sm_shared_keywords "<new-triggers>" "<existing-triggers>"`; overlap → warn.
   - **Relations ledger**: on similar/collision, run `sm_routing_lookup "$(sm_skills_repo)/ROUTING.md" <new> <counterpart>` (기존 관계 확인) → **ROUTING.md에 관계 항목 append를 제안**(행 자격: `백틱` 스킬명 2개+, 관계 1~2줄; 사용자 컨펌 후 쓰기). 관계는 registry digest에 넣지 않는다(digest=정체성만). 활성 스킬 description의 "Not for X — use Y" 1절은 런타임 분기 **캐시**로 별개 유지(서드파티 본문은 불변 — ROUTING.md에만).
   - On duplicate/similar, ask: continue / cancel / replace.
5. **prove (A/B 게이트)** — dedup이 "**같은가**"를 봤으면, prove는 "**더 나은가**"를 본다.
   새 스킬은 인컴번트를 이겨야 들인다. (근거: 사용량 0 ≠ 나쁨. "안 떠올려서"와 "무용"을
   가르는 건 강제 A/B뿐. 지금 설치된 대부분은 이 관문을 안 거쳤다.)
   - **⚠ 사용자와 함께 한다 (자율 판정 금지).** ①스킬의 기능·용도 브리핑 → ②A/B 설계·과정·
     결과를 사용자가 보게 → ③판정은 사용자와 같이. author≠verifier: 만든 내가 혼자 채점하면
     내가 원하는 결론을 확인하게 된다(mandela leakage). 사용자가 verifier다.
   - **인컴번트 지목**: dedup의 similar/distinct 판정에서 경쟁 상대를 정한다. 완전 신규
     능력이면 baseline = **freehand**(스킬 없이 나).
   - **A/B (visigner 팬아웃 패턴)**: 대표 과제 하나에 스킬 有/無(또는 vs 인컴번트)를
     **격리 서브에이전트**로 동시 생성 → 결과 비교. 서로의 산출·존재를 모르게 격리.
   - **티어드**: ①자명한 승리·저비용 → **quick**(이게 지금 하는 것보다 나을까 한 번 되물음,
     서브에이전트 생략) ②진지한 후보·대체재 → **full-ab** ③**판단·프로세스형**(mandela·
     ssotchk류, 산출물 비교 불가) → **forced-real**(그 스킬의 실전 상황에서 강제 사용 vs
     freehand, 결과가 달라지나 — 억지 시험문제 말고 실제/시뮬 상황에서).
   - **판정 4종 → 기록**: install / **fuse** / dormant / reject + 증거 1줄을
     `$(sm_skills_repo)/PROVE-LOG.md`에 append. **기각도 기록**(negatives-as-corpus → 재테스트 면제).
     - **fuse**(융합): 통째 install도 reject도 아니다 — 챌린저가 진 대부분은 버리되 **이긴
       한 조각(방법론·특정 규칙)만 인컴번트에 이식**한다. 무엇을 이식했는지 기록. (예: visigner는
       reject였지만 명조 register·컬러필드 원칙은 taste에 fuse했어야 했다.) 승자독식을 피한다.
   - **reject/fuse면 스킬을 안 들인다** (place/register/link 없음). dormant면 place·register하되 link 생략.
   - ⚠ **소급**(기존 미사용 스킬)은 여기서 배치로 안 태운다 — 사용 텔레메트리로 후보만 뽑고,
     그 스킬의 **실전 상황이 올 때 하나씩** prove. 억지 배치 테스트는 신뢰도가 낮다.
6. **audit** — `sm_audit_check <skill.md>` (fix missing frontmatter); `sm_audit_invocation <skill.md> <upstream_dir>` → the **invocation name** (= place folder name; frontmatter `name` normalized).
7. **place** — `sm_place <src> <invocation_name> [group] [license_file]`. Folder name = invocation name (rename). Group only in the source repo (e.g. `taste-skill/<name>`); third-party → carry LICENSE.
8. **register** — `sm_register_upsert <name> source=… source_type=git|npm|local fork_commit=… license=… upstream_dir=… digest="…" trigger_keywords="…" scope=… link_mode=copy`.
9. **link** — `sm_link <placed_dir> <invocation_name> <scope>` (scope `global` or `project:<path>`). **Flat, per-skill** — never link a group folder whole. If scope unspecified, recommend: always-useful → global; situational/variant → project or leave unlinked (token cost: each active skill's description is resident every session).

## Recommend (project → owned skills)

When the user wants skills *for a project* ("이 프로젝트에 맞는 스킬 추천", "what skills fit here"), or via `/skill-manager:recommend [brief]`:
- `sm_catalog` → owned-skill catalog (`name⇥desc`; cohesive bundle = 1, grab-bag = per-leaf).
- Match the project need (brief + detected stack + its CLAUDE.md/plan) against the catalog **directly — no vectors** (catalog is small; read it whole, handle Korean↔English). Pick top-N, **prioritizing dormant skills** (in `SKILLS_REPO` but unlinked — e.g. `korean/`, `gstack/`).
- Offer to activate: `sm_link "$(sm_skill_dir <name>)" <name> "project:<path>"` (flat symlink into the project; `global` only if asked). Cohesive bundles activate as one umbrella entry.

## Defaults & guards

- Third-party skills are **vendored + symlinked**, not turned into plugins/marketplace entries (that is for your own work).
- Skip broken/dangling symlinks everywhere (they crash indexers).
- Don't eager-backfill digests for the ~400 existing skills; generate lazily when one becomes a prefilter candidate.

## Helpers

`source ${CLAUDE_PLUGIN_ROOT}/lib/common.sh` then `lib/{fetch,select,digest,dedup,audit,place,register,link,recommend,usage,skill_aware,routing}.sh`. Paths via `SKILLS_REPO` / `GLOBAL_SKILLS_DIR` / `SKILL_MANAGER_HOME` (env override).

## Usage stats — 토큰 위생 (관측층 소비)
`sm_usage_auto` → **telemetry DB 우선**(`~/dev/agent/data/claude-code-toolcalls.db`, 멱등 증분·즉답), 없으면 `sm_usage`(transcript jsonl 풀스캔) 폴백. `skill⇥count⇥last_used` 호출순. `/skill-manager:status`가 표시. **활성인데 호출 0 = 매 세션 description 토큰 상주** 후보. 단 ① dormant는 항상 0(무의미) ② 상황대기형(gpt-taste·variant)은 0이어도 유지. ⚠ **강등은 자동 X — 사용자 "스킬 정리" 요청 시에만** 논의.

### 관측층 경계·활용 (⚠ read-only)
- `~/dev/agent/data/*`(calls·skill_versions·events)의 **쓰기 주체는 임포터뿐**(계약: 그 폴더 README). skill-manager는 **SELECT만**(`mode=ro`) — INSERT/UPDATE/스키마 변경 절대 금지.
- **로컬 변조·버전 drift 검사 = `skill_versions`**(SKILL.md sha256 시간축): 설치일 이후 새 sha 등장 = 로컬 수정 or 업데이트. upstream 추적은 registry `fork_commit`과 조합(3점 대조: upstream@HEAD ↔ fork_commit ↔ 우리 사본). 별도 content-hash 저장은 **하지 않는다**(skill_versions가 상위호환 — 현재 해시가 아닌 이력).
