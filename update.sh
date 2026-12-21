#!/bin/bash
# 피칸 주간 갱신 스크립트 (SPEC.md 5번)
# content.js와 history.js를 새로 쓰는 데서 끝난다. 커밋과 푸시는 사람이 한다.
#
# 수동 실행:  ./update.sh
# cron 등록:  SPEC.md 5번 참고

set -euo pipefail

# cron은 PATH를 거의 물려받지 않는다
export PATH="/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:$PATH"
CLAUDE="${CLAUDE_BIN:-/usr/local/bin/claude}"

# 스크립트가 있는 폴더(프로젝트 루트)로 이동. 폴더를 옮겨도 그대로 동작한다
cd "$(cd "$(dirname "$0")" && pwd)"

echo "===== $(date '+%Y-%m-%d %H:%M:%S') 갱신 시작 ($(pwd)) ====="

if [ ! -x "$CLAUDE" ]; then
  echo "오류: claude 실행 파일을 찾을 수 없습니다: $CLAUDE"
  echo "      'which claude'로 경로를 확인하고 CLAUDE_BIN 환경변수나 이 스크립트의 CLAUDE 값을 고치세요."
  exit 1
fi

# 갱신 전 history.js를 보관해 두고, 갱신 후 기존 항목이 바뀌지 않았는지 비교한다
BEFORE_HISTORY="$(mktemp)"
trap 'rm -f "$BEFORE_HISTORY"' EXIT
cp history.js "$BEFORE_HISTORY"

# 실행 전 다른 파일들의 상태를 기록해 두고, 실행 중 바뀐 것만 경고한다
snapshot() {
  git ls-files -mo --exclude-standard 2>/dev/null | grep -vE '^(content\.js|history\.js)$' \
    | while read -r f; do [ -f "$f" ] && echo "$f $(shasum "$f" | cut -c1-12)"; done
}
HAS_GIT=0; command -v git >/dev/null 2>&1 && [ -d .git ] && HAS_GIT=1
[ "$HAS_GIT" = 1 ] && BEFORE_OTHERS="$(snapshot)" || BEFORE_OTHERS=""

"$CLAUDE" -p "$(cat <<'EOP'
SPEC.md를 읽고 이번 주 회차를 만들어줘.

- 먼저 history.js를 읽고, 이미 다룬 뉴스 주제와 용어는 쓰지 말 것
- content.js 전체를 새로 쓸 것. 뉴스 요약(표지 + 본문 3장 + 원문 기사 source)과 용어 설명(표지 + 용어 6개)을 둘 다 채울 것
- week는 "N월 N주차 피칸 주간뉴스", publishedAt은 오늘 날짜(YYYY-MM-DD)로 쓸 것. 주차는 history.js 직전 회차에 1을 더하지 말고 SPEC.md 3-1 "주차 계산"대로 오늘 날짜로 계산할 것
- history.js 배열 맨 뒤에 이번 회차 항목을 추가할 것. 기존 항목은 건드리지 말 것
- history.js의 words에는 용어 설명 list의 용어를 모두 넣을 것
- SPEC.md 2번의 카테고리 규칙, 분량, 중복 방지, 작성 규칙, 저작권 규칙을 지킬 것
- 분량은 공백을 포함한 글자 수로 센다. 쓰고 나서 직접 세어 확인할 것
- 웹 검색으로 최근 7일 안에 나온 실제 기사를 확인하고 쓸 것
- 기사에 없는 내용을 지어내지 말 것
- SPEC.md 2-6 저작권 규칙을 지킬 것: 기사 문장과 제목을 그대로 옮기지 말고 사실만 확인해 새로 쓸 것. 기사 2개 이상을 교차 확인할 것
- source.url은 실제로 열리는 기사 주소일 것. WebFetch로 열어 확인할 것
- content.js와 history.js 외의 파일은 건드리지 말 것
- content.js 맨 위 주석에 있는 "샘플" 안내 문구는 지울 것
EOP
)" --allowedTools "WebSearch,WebFetch,Read,Write,Edit"

echo
echo "----- 결과 점검 -----"

# 실행 중 다른 파일이 바뀌었는지 확인 (git이 있을 때)
if [ "$HAS_GIT" = 1 ]; then
  OTHERS="$(diff <(echo "$BEFORE_OTHERS") <(snapshot) | grep '^>' | awk '{print $2}' || true)"
  if [ -n "$OTHERS" ]; then
    echo "경고: 갱신 중 content.js, history.js 외의 파일이 바뀌었습니다:"
    echo "$OTHERS" | sed 's/^/  - /'
  fi
fi

# 형식 점검 (node가 있을 때만)
if command -v node >/dev/null 2>&1; then
  node - "$BEFORE_HISTORY" <<'EOJS' || { echo "점검 실패. 위 내용을 확인하세요."; exit 1; }
const fs = require("fs");
const load = (file, name) => new Function(fs.readFileSync(file, "utf8") + `\nreturn ${name};`)();
const len = s => Array.from(String(s || "").replace(/\n/g, "")).length;
const problems = [];

let C, H, OLD;
try { C = load("content.js", "CONTENT"); } catch (e) { console.log("content.js 문법 오류: " + e.message); process.exit(1); }
try { H = load("history.js", "HISTORY"); } catch (e) { console.log("history.js 문법 오류: " + e.message); process.exit(1); }
try { OLD = load(process.argv[2], "HISTORY"); } catch (e) { OLD = []; }

// history: 기존 항목 보존 + 1건 추가
if (H.length !== OLD.length + 1) problems.push(`history 항목 수 ${OLD.length} → ${H.length} (1건 추가가 정상)`);
OLD.forEach((h, i) => { if (JSON.stringify(h) !== JSON.stringify(H[i])) problems.push(`history ${i + 1}번째 기존 항목이 바뀜`); });

// 주차: 발행일이 속한 주(월~일)의 목요일이 있는 달과, 그 목요일 날짜를 7로 나눈 올림 (SPEC.md 3-1)
const weekOf = ymd => {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(ymd || ""));
  if (!m) return null;
  const d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
  d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7) + 3); // 그 주 목요일
  return `${d.getUTCMonth() + 1}월 ${Math.ceil(d.getUTCDate() / 7)}주차`;
};
const expectWeek = weekOf(C.publishedAt);
const last = H[H.length - 1] || {};
if (!expectWeek) problems.push(`publishedAt 형식 오류: ${C.publishedAt} (YYYY-MM-DD)`);
else {
  if (C.week !== `${expectWeek} 피칸 주간뉴스`) problems.push(`content.js week "${C.week}" → "${expectWeek} 피칸 주간뉴스"가 정상 (발행일 ${C.publishedAt} 기준)`);
  if (last.week !== expectWeek) problems.push(`history.js 새 항목 week "${last.week}" → "${expectWeek}"가 정상`);
  if (last.publishedAt !== C.publishedAt) problems.push(`history.js 새 항목 publishedAt ${last.publishedAt}이 content.js ${C.publishedAt}와 다름`);
}

// 뉴스 요약
const n = C.news || {};
if (n.category === "정치") problems.push("뉴스 카테고리가 정치 (제외 대상)");
(n.coverTitle || []).forEach(l => len(l) > 15 && problems.push(`표지 제목 15자 초과: ${l}`));
if ((n.pages || []).length !== 3) problems.push(`본문 ${(n.pages || []).length}장 (3장이 정상)`);
(n.pages || []).forEach((p, i) => {
  if (len(p.heading) > 12) problems.push(`본문${i + 1} 소제목 12자 초과`);
  const b = len(p.body);
  if (b < 200 || b > 280) problems.push(`본문${i + 1} ${b}자 (200~280)`);
  if (!String(p.body).includes(p.highlight)) problems.push(`본문${i + 1} 강조 구절이 본문에 없음`);
  // 2-5: 한 문장 40자 이내, 해요체, 묻고 답하는 말투 금지 (index.html과 같은 방식으로 문장을 나눈다)
  String(p.body || "").replace(/([.?!])\s+/g, "$1\u0000").split("\u0000").map(s => s.trim()).filter(Boolean).forEach(s => {
    if (len(s) > 40) problems.push(`본문${i + 1} 40자 넘는 문장 (${len(s)}자): ${s.slice(0, 20)}…`);
    if (/\?$/.test(s)) problems.push(`본문${i + 1} 질문형 문장: ${s.slice(0, 20)}…`);
    else if (!/요\.$/.test(s)) problems.push(`본문${i + 1} 해요체가 아닌 문장: ${s.slice(0, 20)}…`);
  });
  // 2-1: 소제목은 내용을 담은 명사구. 역할 이름이나 "~나", "?"로 끝나는 형식 금지
  if (/(있었나|그런가|달라지나|[나까]\??|\?)$/.test(String(p.heading || "").trim())) problems.push(`본문${i + 1} 소제목이 질문형: ${p.heading}`);
});
// 2-1: 표지 제목은 질문형 금지
(n.coverTitle || []).forEach(l => /\?\s*$/.test(l) && problems.push(`표지 제목이 질문형: ${l}`));
// 2-6: 표지 제목 줄(8자 이상)이 원문 기사 제목에 그대로 들어 있으면 안 된다 (공백·문장부호 무시. 짧은 주어는 겹쳐도 된다)
const norm = s => String(s || "").replace(/[\s,.'"‘’“”…·!?]/g, "");
const srcTitle = norm(n.source && n.source.title);
(n.coverTitle || []).forEach(l => { const t = norm(l); if (t.length >= 8 && srcTitle.includes(t)) problems.push(`표지 제목이 기사 제목과 같음: ${l}`); });
if (!n.source || !/^https?:\/\//.test(n.source.url || "")) problems.push("원문 기사 URL 없음");

// 용어 설명
const w = C.words || {};
if ((w.list || []).length !== 6) problems.push(`용어 ${(w.list || []).length}개 (6개가 정상)`);
(w.list || []).forEach(x => {
  if (len(x.desc) > 36) problems.push(`${x.word} 설명 36자 초과 (${len(x.desc)}자)`);
  if (/\n/.test(x.desc || "")) problems.push(`${x.word} 설명에 줄바꿈이 들어 있음`);
  if (!String(x.desc || "").includes(x.highlight)) problems.push(`${x.word} 강조 구절이 설명에 없음`);
});

// 중복: 이번 용어가 지난 회차에 있었는지
const used = new Set(OLD.flatMap(h => h.words || []));
(w.list || []).forEach(x => used.has(x.word) && problems.push(`이미 다룬 용어: ${x.word}`));

console.log(`${C.week} / 뉴스: ${n.category} · ${(n.coverTitle || []).join(" ")} / 용어: ${w.category}`);
console.log(`원문: ${n.source && n.source.url}`);
if (problems.length) { console.log("\n확인 필요:"); problems.forEach(p => console.log("  - " + p)); }
else console.log("형식 점검 통과");
EOJS
fi

echo
echo "갱신 완료. index.html을 열어 내용과 원문 기사를 확인한 뒤 직접 커밋·푸시하세요."
