#!/bin/sh
# Publish a built, signed apk feed to the gh-pages branch.
#
# The feed branch is rewritten as a single orphan commit each time, so package
# binaries never accumulate in the repository's history and a clone always
# costs one copy of the current packages.
#
# Usage: tools/publish-feed.sh <dir containing APKINDEX.tar.gz and *.apk>
set -eu

SRC=${1:-}
ARCH=${ARCH:-aarch64}
BRANCH=${BRANCH:-gh-pages}

die() { echo "publish-feed: $*" >&2; exit 1; }

[ -n "$SRC" ] || die "usage: $0 <feed dir>"
[ -f "$SRC/APKINDEX.tar.gz" ] || die "no APKINDEX.tar.gz in $SRC"
ls "$SRC"/*.apk >/dev/null 2>&1 || die "no .apk files in $SRC"

# The index must be signed, or apk will reject the feed unless every install
# passes --allow-untrusted.
tar tzf "$SRC/APKINDEX.tar.gz" | grep -q '^\.SIGN\.RSA\.' \
  || die "APKINDEX.tar.gz is not signed (run abuild-sign on it first)"

REPO=$(git rev-parse --show-toplevel)
ORIGIN=$(git -C "$REPO" remote get-url origin)
KEY="$REPO/biscuit-apk.rsa.pub"
[ -f "$KEY" ] || die "missing $KEY"

# The key that signed the index must be the key we publish, or the device will
# fetch a key it cannot verify anything with.
SIGNER=$(tar tzf "$SRC/APKINDEX.tar.gz" | sed -n 's/^\.SIGN\.RSA\.//p' | head -1)
[ "$SIGNER" = "$(basename "$KEY")" ] \
  || die "index was signed by '$SIGNER' but this repo publishes '$(basename "$KEY")'"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/edge/$ARCH"
cp "$SRC"/*.apk "$SRC/APKINDEX.tar.gz" "$TMP/edge/$ARCH/"

# Release notes. The Echo fetches the notes of a waiting update from
# <repository line minus its last part>/notes/<release>.md, one folder above
# .../edge, so they go to notes/ beside edge/ on the site. tools/ci/feed.sh in
# pmaports writes them as <feed dir>/notes/<release>.md.
#
# The site is rewritten as one fresh commit, so notes of earlier releases are
# carried over from the branch as it stands on the origin; a release in this
# feed folder replaces its own earlier file. Nothing is published unless every
# file passes the checks below. NOTES=0 publishes no notes from this feed
# folder (earlier ones are still carried over).
NOTES=${NOTES:-1}
# The Echo refuses a notes file over this size (NOTES_MAX= in
# device/testing/device-amazon-biscuit/biscuit-pkgjob.sh of pmaports-biscuit,
# 65536 at v1.1); this repository has no copy of that file to read it from.
NOTES_MAX=65536
mkdir -p "$TMP/notes"

# The Echo's own rule for a release name (release_name_ok in biscuit-pkgjob.sh).
release_name_ok() {
  case $1 in
    ''|*[!0-9a-z.-]*) return 1 ;;
  esac
  printf '%s\n' "$1" | grep -Eqx 'v[0-9]+\.[0-9]+(\.[0-9]+)?(-[a-z]+)?'
}

# Earlier notes: from the origin's current branch, if it has one. A branch
# that does not exist yet is the first publish; a branch that cannot be read
# stops the run, because publishing without it would delete those notes.
rc=0
git ls-remote --exit-code --heads "$ORIGIN" "$BRANCH" >/dev/null 2>&1 || rc=$?
case $rc in
  0)
    OLD="$TMP.old"
    mkdir -p "$OLD"
    trap 'rm -rf "$TMP" "$OLD"' EXIT
    git -C "$OLD" init -q
    git -C "$OLD" fetch -q --depth 1 "$ORIGIN" "$BRANCH" \
      || die "cannot read $BRANCH of $ORIGIN to keep its earlier notes"
    if [ -n "$(git -C "$OLD" ls-tree --name-only FETCH_HEAD notes/)" ]; then
      git -C "$OLD" archive FETCH_HEAD notes | tar -x -C "$TMP"
    fi
    ;;
  2) echo "publish-feed: no $BRANCH on the origin yet: no earlier notes to keep" ;;
  *) die "cannot reach $ORIGIN to read its earlier notes (ls-remote exit $rc)" ;;
esac
KEPT=$(ls -1 "$TMP/notes" | wc -l | tr -d ' ')

NEW=0
if [ "$NOTES" = 0 ]; then
  echo "publish-feed: NOTES=0: no notes taken from $SRC; $KEPT earlier note file(s) kept"
elif [ ! -d "$SRC/notes" ]; then
  echo "publish-feed: no notes/ folder in $SRC: publishing no new release notes ($KEPT earlier note file(s) kept); the Echo's pages then link to the release instead"
else
  for f in "$SRC"/notes/* "$SRC"/notes/.[!.]*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    n=$(basename "$f")
    case $n in
      *.md) ;;
      *) die "notes/$n is not a release notes file (<release>.md)" ;;
    esac
    release_name_ok "${n%.md}" \
      || die "notes/$n: '${n%.md}' is not a release name the Echo asks for (like v1.1 or v1.0.1)"
    [ -f "$f" ] && [ ! -L "$f" ] || die "notes/$n is not a regular file"
    size=$(wc -c < "$f" | tr -d ' ')
    [ "$size" -gt 0 ] || die "notes/$n is empty, which the Echo refuses"
    [ "$size" -le "$NOTES_MAX" ] \
      || die "notes/$n is $size bytes, over the Echo's cap of $NOTES_MAX bytes (NOTES_MAX in biscuit-pkgjob.sh), which it refuses"
    cp "$f" "$TMP/notes/$n"
    NEW=$((NEW + 1))
  done
  [ "$NEW" -gt 0 ] || echo "publish-feed: notes/ in $SRC holds no files: publishing no new release notes"
  echo "publish-feed: notes: $NEW from $SRC, $KEPT earlier file(s) on the site"
fi
rmdir "$TMP/notes" 2>/dev/null || true
cp "$KEY" "$TMP/"
cp "$REPO/.gitattributes" "$TMP/"
: > "$TMP/.nojekyll"

cat > "$TMP/index.html" <<'HTML'
<!doctype html>
<meta charset="utf-8">
<title>biscuit-apk</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
  :root { color-scheme: light dark; --fg:#1c1c1e; --bg:#fbfbfd; --mut:#6b6b70; --line:#dcdce1; }
  @media (prefers-color-scheme: dark) {
    :root { --fg:#e9e9ec; --bg:#141416; --mut:#9a9aa1; --line:#2c2c31; }
  }
  body { margin:0 auto; padding:2.5rem 1rem; max-width:44rem; background:var(--bg); color:var(--fg);
         font:16px/1.6 ui-sans-serif,-apple-system,Segoe UI,Roboto,sans-serif; }
  h1 { font-size:1.6rem; margin:0 0 .25rem; }
  p.sub { color:var(--mut); margin:0 0 2rem; }
  pre { background:color-mix(in srgb, var(--fg) 6%, transparent); border:1px solid var(--line);
        border-radius:8px; padding:.85rem 1rem; overflow-x:auto; font-size:.9rem; }
  code { font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace; }
  h2 { font-size:1.05rem; margin:2rem 0 .5rem; }
  a { color:inherit; }
</style>
<h1>biscuit-apk</h1>
<p class="sub">Signed apk feed for the postmarketOS port of the Amazon Echo Dot 2 (2016, <code>biscuit</code>).</p>
<h2>Add the feed</h2>
<pre><code>wget -O /etc/apk/keys/biscuit-apk.rsa.pub \
  https://liamtw22.github.io/biscuit-apk/biscuit-apk.rsa.pub
echo 'https://liamtw22.github.io/biscuit-apk/edge' &gt;&gt; /etc/apk/repositories
apk update</code></pre>
<h2>Install</h2>
<pre><code>apk add device-amazon-biscuit            # the device
apk add device-amazon-biscuit-voice      # + voice assistant
apk add device-amazon-biscuit-sendspin   # + music speaker</code></pre>
<p class="sub">A device installed from a release zip already has the key and the feed configured.</p>
<h2>Source</h2>
<p>Packages: <a href="https://github.com/liamtw22/pmaports-biscuit">github.com/liamtw22/pmaports-biscuit</a><br>
Kernel: <a href="https://github.com/liamtw22/linux-mtk/tree/biscuit-7.3.10">github.com/liamtw22/linux-mtk</a> (branch <code>biscuit-7.3.10</code>)<br>
Feed tooling: <a href="https://github.com/liamtw22/biscuit-apk">github.com/liamtw22/biscuit-apk</a></p>
<h2>Contents</h2>
HTML

# GitHub Pages serves no directory listings, so the page lists the files itself.
{
  echo '<pre><code>'
  for f in "$SRC"/*.apk "$SRC/APKINDEX.tar.gz"; do
    n=$(basename "$f")
    echo "<a href=\"edge/$ARCH/$n\">edge/$ARCH/$n</a>"
  done
  if [ -d "$TMP/notes" ]; then
    for f in "$TMP"/notes/*.md; do
      n=$(basename "$f")
      echo "<a href=\"notes/$n\">notes/$n</a>"
    done
  fi
  echo '</code></pre>'
} >> "$TMP/index.html"

# The repository URL people copy from the posts is .../edge, and a browser
# opening it (or .../edge/aarch64/) got Pages' bare 404, which reads as a dead
# feed. apk never asks for these directories - it appends
# /<arch>/APKINDEX.tar.gz - so a small page in each changes nothing for apk.
# $1 file, $2 page title, $3 path back to the site root; the body is on stdin.
dir_page() {
  {
    printf '<!doctype html>\n<meta charset="utf-8">\n<title>%s</title>\n' "$2"
    echo '<meta name="viewport" content="width=device-width,initial-scale=1">'
    echo '<style>body{margin:0 auto;padding:2rem 1rem;max-width:44rem;font:16px/1.6 ui-sans-serif,-apple-system,Segoe UI,Roboto,sans-serif}'
    echo 'code{font-family:ui-monospace,Menlo,Consolas,monospace}</style>'
    printf '<h1>%s</h1>\n' "$2"
    echo '<p>This is an apk package repository for the Echo Dot 2 postmarketOS port. It is used by <code>apk</code> on the device, not browsed:'
    printf ' see <a href="%s">the feed page</a> for how to add it.</p>\n' "$3"
    cat
  } > "$1"
}
dir_page "$TMP/edge/index.html" "biscuit-apk: edge" "../" <<HTML
<p><a href="$ARCH/">$ARCH/</a></p>
HTML
{
  echo '<pre><code>'
  for f in "$SRC"/*.apk "$SRC/APKINDEX.tar.gz"; do
    n=$(basename "$f")
    echo "<a href=\"$n\">$n</a>"
  done
  echo '</code></pre>'
} | dir_page "$TMP/edge/$ARCH/index.html" "biscuit-apk: edge/$ARCH" "../../"

STAMP=$(date -u '+%Y-%m-%d %H:%M UTC')
COUNT=$(ls -1 "$SRC"/*.apk | wc -l | tr -d ' ')

cd "$TMP"
git init -q -b "$BRANCH"
git add -A
git -c user.name="$(git -C "$REPO" config user.name)" \
    -c user.email="$(git -C "$REPO" config user.email)" \
    commit -q -m "feed: $COUNT package(s), $STAMP"

echo "about to force-push this to $BRANCH of $ORIGIN:"
git -c core.pager=cat show --stat --oneline HEAD | sed 's/^/  /'
printf 'continue? [y/N] '
read -r reply
case "$reply" in
  y|Y|yes|YES) ;;
  *) die "aborted" ;;
esac

git push --force "$ORIGIN" "$BRANCH"
echo "published. Pages must be set to deploy from branch '$BRANCH' / root."
