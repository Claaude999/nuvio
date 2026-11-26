#!/usr/bin/env bash
# Türkçe dublaj eklentisini, TEMİZ bir NuvioTV-Fork (ysosrs123/NuvioTV-Fork) çalışma klasörüne uygular.
#   kullanım:  dub-addon/apply.sh <fork-klasörü>
# Ortam değişkenleri (hepsi isteğe bağlı):
#   DUB_RELEASE_OWNER / DUB_RELEASE_REPO : uygulama içi güncelleyicinin bakacağı depo (APK'nın yayınlandığı depo)
#   DUB_REV                              : bu fork sürümü için eklenti sürüm sayacı (1,2,3…)
#   UPSTREAM_VERSION_NAME / _CODE        : fork sürümünün adı/kodu (verilmezse app/build.gradle.kts'ten okunur)
set -euo pipefail

ADDON="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${1:?kullanım: apply.sh <fork-klasörü>}"
cd "$TARGET"

OWNER="${DUB_RELEASE_OWNER:-Claaude999}"
REPO="${DUB_RELEASE_REPO:-nuvio}"
REV="${DUB_REV:-1}"

# --- 1) Yeni dosyalar (overlay): upstream'de aynı yolda dosya varsa dur -------------
while IFS= read -r -d '' f; do
  rel="${f#"$ADDON/overlay/"}"
  if git ls-files --error-unmatch "$rel" >/dev/null 2>&1; then
    echo "::error::OVERLAY ÇAKIŞMASI: upstream artık '$rel' dosyasını içeriyor. Eklentideki kopya yerine upstream'inkiyle birleştirilmeli (bkz. dub-addon/README.md)."
    exit 3
  fi
  mkdir -p "$(dirname "$rel")"
  cp "$f" "$rel"
done < <(find "$ADDON/overlay" -type f -print0)
echo "overlay: $(find "$ADDON/overlay" -type f | wc -l) yeni dosya eklendi"

# --- 2) Mevcut dosyalardaki küçük KANCALAR + sınıf sonuna eklenen üyeler ---------------
#     (satır numarasına bağlı değil; her kanca fonksiyon/sınıf adıyla kapsamlanır, bkz. scripts/apply-hooks.py)
if ! python3 -I "$ADDON/scripts/apply-hooks.py" "$ADDON"; then
  echo "::error::Eklenti kancaları güncel Nuvio koduyla birleşemedi. Elle çözüm gerekli (bkz. dub-addon/README.md)."
  exit 2
fi

# --- 3) Güncelleyiciyi bu depoya yönlendir + sürüm numarası ---------------------------
#     Fork'un build.gradle.kts'i sürümü gradle özelliğinden okur (`providers.gradleProperty(..) ?: "1.1.0"`),
#     bu yüzden değerler her iki biçimde de (düz ya da `?:` yedekli) satırın sonundaki sabitten alınır ve
#     satır düz sabitle değiştirilir.
GRADLE=app/build.gradle.kts
base_name="${UPSTREAM_VERSION_NAME:-$(grep -E '^[[:space:]]*versionName = ' "$GRADLE" | head -1 | grep -oE '"[^"]+"' | tail -1 | tr -d '"')}"
base_code="${UPSTREAM_VERSION_CODE:-$(grep -E '^[[:space:]]*versionCode = ' "$GRADLE" | head -1 | grep -oE '[0-9]+' | tail -1)}"
[ -n "$base_name" ] && [ -n "$base_code" ] || { echo "::error::versionName/versionCode bulunamadı"; exit 4; }
base_name="${base_name#v}"

case "$base_name" in
  *-*) new_name="${base_name}.dub.${REV}" ;;   # 1.2.0-arc.3 -> 1.2.0-arc.3.dub.1
  *)   new_name="${base_name}-dub.${REV}"  ;;   # 1.2.0       -> 1.2.0-dub.1
esac
new_code=$(( base_code * 1000 + (REV % 1000) ))

python3 - "$GRADLE" "$OWNER" "$REPO" "$new_name" "$new_code" <<'PY'
import re, sys
path, owner, repo, name, code = sys.argv[1:6]
s = open(path, encoding="utf-8").read()
def sub1(pat, rep, what):
    global s
    s, n = re.subn(pat, rep, s, count=1, flags=re.M)
    if n != 1:
        sys.exit("::error::build.gradle.kts: %s bulunamadı" % what)
sub1(r'^([ \t]*versionName = ).*$', lambda m: '%s"%s"' % (m.group(1), name), "versionName")
sub1(r'^([ \t]*versionCode = ).*$', lambda m: '%s%s' % (m.group(1), code), "versionCode")
sub1(r'("GITHUB_OWNER", )"[^\n]*"\)', lambda m: '%s"\\"%s\\"")' % (m.group(1), owner), "GITHUB_OWNER")
sub1(r'("GITHUB_REPO", )"[^\n]*"\)', lambda m: '%s"\\"%s\\"")' % (m.group(1), repo), "GITHUB_REPO")
# Fork'ta yeniden adlandırma için ikinci ad var; güncelleyici indirme önekini iki addan da kabul eder.
s, _ = re.subn(r'("GITHUB_REPO_NEW_NAME", )"[^\n]*"\)', lambda m: '%s"\\"%s\\"")' % (m.group(1), repo), s, count=1)
open(path, "w", encoding="utf-8").write(s)
PY

grep -E '"GITHUB_OWNER"' "$GRADLE" | grep -q "\\\\\"${OWNER}\\\\\"" \
  && grep -E '"GITHUB_REPO"' "$GRADLE" | grep -q "\\\\\"${REPO}\\\\\"" \
  && grep -q "versionName = \"${new_name}\"" "$GRADLE" \
  && grep -q "versionCode = ${new_code}\$" "$GRADLE" \
  || { echo "::error::build.gradle.kts düzenlemesi doğrulanamadı"; exit 5; }

echo "VERSION_NAME=${new_name}"
echo "VERSION_CODE=${new_code}"
echo "UPSTREAM_VERSION=${base_name}"
