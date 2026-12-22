#!/usr/bin/env bash
# ISP Management Solution - TRIAL VERSION installer (Ubuntu / Debian)
#
#   curl -fsSLO <link to install-ispmstrial.sh> && sudo bash install-ispmstrial.sh
#
# It asks one thing: the package password. Everything else is fixed:
#   web port 8080, service "ispmstrial", no customer portal, no HTTPS name.
# The package (ispmstrial.rar) is taken from the same folder as this script if it is there,
# otherwise it is downloaded from PKG_URL below.
# Re-running it is safe: it replaces the program files and keeps the data.
# The trial is the full package for 1 hour of use. When the trial time ends, the trial removes itself from this server (program, service and
# its data; the MikroTik router is not touched), and installing it again on the same server is refused.
set -euo pipefail

# ------------------------------------------------------------------ settings (fixed for the trial)
PKG_URL="${PKG_URL:-https://github.com/YOUR-GITHUB-NAME/YOUR-REPO/releases/latest/download/ispmstrial.rar}"   # <- put your GitHub link here
PKG_NAME="ispmstrial.rar"
PORT=8080
DIR=/opt/trial/ispmstrial
SVC=ispmstrial
SVC_USER=ispmstrial
STATE_DIR=/var/lib/.ispmst
TRIAL_USE_MIN=60     # the trial ends after this many minutes of use, counted while it runs (0 = no use limit)
TRIAL_DAYS=0         # or: the trial ends this many days after the first install (0 = no date limit)
CLK=/var/lib/.ismc       # trial clock folder (root only writes it)
COMPILE=${COMPILE:-1}    # 1 = compile the program on this server so no readable Python is left, and lock it to this machine
                         #     (needs a C compiler + a few minutes); 0 = install the readable Python (for testing only)
REC=$CLK/r               # trial record; it stays after removal so the trial cannot start again on this server
PY="${PYTHON:-python3}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || pwd)"

say()  { echo "==> $*"; }
fail() { echo "!! $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || fail "Please run as root:  sudo bash $0"
command -v apt-get >/dev/null 2>&1 || fail "This installer is for Ubuntu or Debian (apt-get was not found)."
command -v systemctl >/dev/null 2>&1 || fail "systemd is needed to run the service."

rec_get() { sed -n "s/^$1=//p" "$REC" 2>/dev/null | head -n1; }
if [ -f "$REC" ]; then
  r_end="$(rec_get end)"; r_lim="$(rec_get limit)"; r_used="$(rec_get used)"; now="$(date +%s)"
  if grep -q '^removed=' "$REC" || { [ "${r_end:-0}" -gt 0 ] && [ "$now" -ge "${r_end:-0}" ]; } \
     || { [ "${r_lim:-0}" -gt 0 ] && [ "${r_used:-0}" -ge "${r_lim:-0}" ]; }; then
    echo
    echo "  The free trial of ISP Management Solution on this server has ended."
    echo "  Purchase the full package to keep using it."
    echo
    exit 1
  fi
fi

echo
echo "  ISP Management Solution - Trial Version"
echo "  --------------------------------------"
echo

# The password is asked first, so the rest can run unattended. It is read from the keyboard even when
# this script is piped (curl ... | sudo bash).
PW="${ISPMST_PW:-}"
if [ -z "$PW" ]; then
  if [ -r /dev/tty ] && [ -w /dev/tty ] && { : >/dev/tty; } 2>/dev/null; then   # a keyboard is really there
    printf "  Package password: " >/dev/tty
    IFS= read -rs PW </dev/tty || true
    printf "\n" >/dev/tty
  else
    printf "  Package password: " >&2
    IFS= read -rs PW || true
    printf "\n" >&2
  fi
fi
[ -n "$PW" ] || fail "No password given."

# ------------------------------------------------------------------ apt mirror fallback (from the full installer)
APT_MIRROR_FALLBACK="${APT_MIRROR_FALLBACK:-1}"
APT_MIRROR_SWITCHED=0
exec 3>&1
apt_source_files() {
  local f
  for f in /etc/apt/sources.list /etc/apt/sources.list.d/ubuntu.sources /etc/apt/sources.list.d/debian.sources; do
    [ -s "$f" ] && printf '%s\n' "$f"
  done
  return 0
}
# apt_mirror_tool list|fix FILE...   list: prints the mirror hosts it would change; fix: changes them and prints "old -> new"
apt_mirror_tool() {
  command -v perl >/dev/null 2>&1 || return 1
  perl -e '
    use strict; use warnings;
    my $mode = shift @ARGV; my %seen;
    my %main = map { $_ => 1 } qw(archive.ubuntu.com ports.ubuntu.com security.ubuntu.com deb.debian.org security.debian.org);
    my %target = ("ubuntu" => "http://archive.ubuntu.com/ubuntu", "ubuntu-ports" => "http://ports.ubuntu.com/ubuntu-ports", "debian" => "http://deb.debian.org/debian");
    sub official { my $h = shift; return $h =~ /(^|\.)(ubuntu\.com|debian\.org)$/i; }
    # returns the new URI, or undef when this URI is left alone
    sub fixuri {
      my ($uri, $trusted) = @_;
      my ($host, $last) = $uri =~ m{^https?://(?:[^/\@]*\@)?([A-Za-z0-9.-]+)(?::\d+)?(?:/[^\s]*?)?/(ubuntu|ubuntu-ports|debian)/?$}i or return undef;
      $host = lc $host; $last = lc $last;
      return undef if $main{$host};
      return undef if $host =~ /launchpad|jellyfin|docker|nodesource|ppa\./;
      return undef unless $trusted || official($host);
      return $target{$last};
    }
    for my $file (@ARGV) {
      open(my $in, "<", $file) or next; local $/; my $text = <$in>; close $in;
      my @changes; my $out;
      if ($file =~ /\.sources$/) {
        my @parts = split /(\n[ \t]*\n)/, $text, -1;
        for my $p (@parts) {
          next if $p =~ /^\s*$/;
          my ($sb) = $p =~ /^Signed-By:[ \t]*([^\n]*)/mi;
          my $trusted = defined $sb && $sb =~ /(ubuntu|debian)-archive-keyring/i;
          $p =~ s{^(URIs:[ \t]*)([^\n]*)}{
            my ($k, $v) = ($1, $2);
            my @u = split /\s+/, $v; my ($hit, %dup) = (0);
            for (@u) { next if $_ eq ""; my $n = fixuri($_, $trusted); if (defined $n && $n ne $_) { push @changes, "$_ -> $n"; $_ = $n; $hit = 1; } }
            $hit ? $k . join(" ", grep { $_ ne "" && !$dup{$_}++ } @u) : $k . $v;
          }gmie;
        }
        $out = join "", @parts;
      } else {
        my @lines = split /(\n)/, $text, -1;
        for my $l (@lines) {
          next unless $l =~ /^(\s*deb(?:-src)?\s+)(\[[^\]]*\]\s+)?(\S+)(.*)$/;
          my ($a, $opt, $uri, $rest) = ($1, $2 // "", $3, $4);
          my $trusted;
          if ($opt =~ /signed-by=(\S+?)[\s\]]/i) { $trusted = $1 =~ /(ubuntu|debian)-archive-keyring/i; }
          else { $trusted = ($file eq "/etc/apt/sources.list" || $file =~ m{/sources\.list$}); }
          my $n = fixuri($uri, $trusted);
          if (defined $n && $n ne $uri) { push @changes, "$uri -> $n"; $l = $a . $opt . $n . $rest; }
        }
        $out = join "", @lines;
      }
      if ($mode eq "list") {
        for (@changes) { my ($h) = m{^https?://(?:[^/\@]*\@)?([A-Za-z0-9.-]+)}; print lc($h), "\n" unless $seen{lc $h}++; }
      } elsif (@changes) {
        open(my $o, ">", "$file.ispmst-new") or die "cannot write $file.ispmst-new: $!\n"; print $o $out; close $o or die;
        my @st = stat $file; chmod($st[2] & 07777, "$file.ispmst-new") if @st;
        rename("$file.ispmst-new", $file) or die "cannot replace $file: $!\n";
        my %once; print "   $file: $_\n" for grep { !$once{$_}++ } @changes;
      }
    }
  ' "$@"
}
# apt_mirror_failed LOGFILE: true when apt could not download from a mirror that apt_mirror_tool can switch
apt_mirror_failed() {
  local log="$1" hosts h
  grep -qE '403 +Forbidden|404 +Not Found|Hash Sum mismatch|File has unexpected size|Mirror sync in progress|Unable to fetch some archives|Failed to fetch|Some index files failed to download|Could not connect to|Could not resolve|Temporary failure resolving|Connection failed|Connection timed out|Unable to connect to|Clearsigned file isn.t valid|503 +Service Unavailable|502 +Bad Gateway' "$log" || return 1
  mapfile -t _apt_files < <(apt_source_files)
  [ "${#_apt_files[@]}" -gt 0 ] || return 1
  hosts="$(apt_mirror_tool list "${_apt_files[@]}" 2>/dev/null)" || return 1
  [ -n "$hosts" ] || return 1
  # only when the failing lines name one of those mirrors (a failing Jellyfin or PPA repository is not a reason to switch)
  for h in $hosts; do
    grep -E '^(Err|E|W):' "$log" | grep -qiF "://$h/" && return 0
    grep -E '^(Err|E|W):' "$log" | grep -qiF "://$h " && return 0
  done
  return 1
}
apt_switch_to_main_mirror() {
  local bak f
  mapfile -t _apt_files < <(apt_source_files)
  [ "${#_apt_files[@]}" -gt 0 ] || return 1
  bak="/etc/apt/ispmstrial-mirror-backup-$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$bak" || return 1
  : > "$bak/RESTORE.txt"
  for f in "${_apt_files[@]}"; do
    cp -a "$f" "$bak/" || return 1
    echo "sudo cp -a $bak/$(basename "$f") $f" >> "$bak/RESTORE.txt"
  done
  echo "sudo apt-get update" >> "$bak/RESTORE.txt"
  echo "!! The package mirror refused or lost a download. Switching to the main server:" >&3
  if ! apt_mirror_tool fix "${_apt_files[@]}" >&3; then
    for f in "${_apt_files[@]}"; do cp -a "$bak/$(basename "$f")" "$f" 2>/dev/null || true; done
    echo "!! Could not change the package sources; they were left as they were." >&3; return 1
  fi
  echo "   The original package sources are kept in $bak" >&3
  echo "   To go back to the old mirror later, run the lines in $bak/RESTORE.txt" >&3
  return 0
}
apt_get() {
  local log rc=0
  log="$(mktemp)"
  if apt-get "$@" >"$log" 2>&1; then rc=0; else rc=$?; fi
  if [ "$rc" != "0" ]; then tail -n 5 "$log" >&2; fi
  if [ "$APT_MIRROR_FALLBACK" = "1" ] && [ "$APT_MIRROR_SWITCHED" = "0" ] && apt_mirror_failed "$log"; then
    if [ "${1:-}" = "update" ] && [ "$rc" = "0" ] && ! grep -qE '^(W|E):.*(Failed to fetch|Some index files failed)' "$log"; then rm -f "$log"; return 0; fi
    APT_MIRROR_SWITCHED=1
    if apt_switch_to_main_mirror; then
      echo "   Refreshing the package lists from the main server" >&3
      apt-get update -y >/dev/null 2>&1 || true
      if [ "${1:-}" != "update" ]; then rc=0; apt-get "$@" >/dev/null 2>&1 || rc=$?; else rc=0; fi
    fi
  fi
  rm -f "$log"
  return "$rc"
}
export DEBIAN_FRONTEND=noninteractive

# ------------------------------------------------------------------ system packages
say "Installing system packages (this can take a few minutes)"
apt_get update -y || true
apt_get install -y python3 python3-venv python3-pip curl sqlite3 poppler-utils openssl ca-certificates \
  || fail "Could not install Python and the tools it needs. Check the internet connection and run this again."
apt_get install -y tesseract-ocr || true

# unrar opens the password-protected package. On Ubuntu it is in "multiverse", on Debian in "non-free".
enable_multiverse() {
  if command -v add-apt-repository >/dev/null 2>&1; then add-apt-repository -y multiverse >/dev/null 2>&1 && return 0; fi
  local f changed=0
  for f in /etc/apt/sources.list.d/ubuntu.sources /etc/apt/sources.list.d/debian.sources; do
    [ -f "$f" ] || continue
    if [[ "$f" == *ubuntu* ]]; then grep -q '^Components:.*multiverse' "$f" || { sed -i '/^Components:/ s/$/ multiverse/' "$f"; changed=1; }
    else grep -q '^Components:.*non-free\b' "$f" || { sed -i '/^Components:/ s/$/ non-free/' "$f"; changed=1; }; fi
  done
  if [ -f /etc/apt/sources.list ] && grep -qE '^deb .*ubuntu' /etc/apt/sources.list && ! grep -qE '^deb .*multiverse' /etc/apt/sources.list; then
    sed -i -E '/^deb .*ubuntu/ s/$/ multiverse/' /etc/apt/sources.list; changed=1
  fi
  [ "$changed" = 1 ]
}
say "Installing unrar"
if ! command -v unrar >/dev/null 2>&1; then
  apt_get install -y unrar >/dev/null 2>&1 || { enable_multiverse; apt_get update -y || true; apt_get install -y unrar; } || true
fi
if ! command -v unrar >/dev/null 2>&1; then
  echo "   unrar is not available here; trying unar instead"
  apt_get install -y unar || apt_get install -y 7zip-rar || apt_get install -y p7zip-rar || true
fi
command -v unrar >/dev/null 2>&1 || command -v unar >/dev/null 2>&1 || command -v 7z >/dev/null 2>&1 || command -v 7zz >/dev/null 2>&1 \
  || fail "No program to open RAR files could be installed. Enable the multiverse repository, run  sudo apt install unrar  and run this again."

"$PY" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' || fail "Python 3.9 or newer is needed."

# ------------------------------------------------------------------ the package
WORK="$(mktemp -d /tmp/.ispmst.XXXXXXXX)"
cleanup() { rm -rf -- "${WORK:?}"; }
trap cleanup EXIT
chmod 700 "$WORK"
say "Getting the package"
if [ -f "$HERE/$PKG_NAME" ]; then cp "$HERE/$PKG_NAME" "$WORK/p.rar"
else
  case "$PKG_URL" in *YOUR-GITHUB-NAME*) fail "The package link is not set in this script (PKG_URL), and $PKG_NAME is not next to it.";; esac
  curl -fsSL --retry 3 -o "$WORK/p.rar" "$PKG_URL" || fail "Could not download the package. Check the internet connection and run this again."
fi

say "Opening the package"
mkdir -p "$WORK/x"
extract() {
  if command -v unrar >/dev/null 2>&1; then unrar x -inul -o+ -p"$PW" "$WORK/p.rar" "$WORK/x/" >/dev/null 2>&1 && return 0; fi
  if command -v unar >/dev/null 2>&1; then unar -q -f -p "$PW" -o "$WORK/x" "$WORK/p.rar" >/dev/null 2>&1 && return 0; fi
  for z in 7zz 7z; do command -v $z >/dev/null 2>&1 && $z x -y -p"$PW" -o"$WORK/x" "$WORK/p.rar" >/dev/null 2>&1 && return 0; done
  return 1
}
extract || fail "Wrong package password, or the package is damaged."
SRC="$(dirname "$(find "$WORK/x" -name app.py -path '*ispmstrial*' | head -n1)")"
for f in app.py trial.py acs.py index.html portal.html requirements.txt ismcd; do
  [ -f "$SRC/$f" ] || fail "The package is not complete ($f is missing)."
done

# ------------------------------------------------------------------ trial record
mkdir -p "$CLK"; chown root:root "$CLK"; chmod 755 "$CLK"
if [ ! -f "$REC" ]; then
  now="$(date +%s)"; end=0; [ "$TRIAL_DAYS" -gt 0 ] && end=$((now + TRIAL_DAYS * 86400))
  printf 'start=%s\nend=%s\nlimit=%s\nused=0\nlast=%s\n' "$now" "$end" "$((TRIAL_USE_MIN * 60))" "$now" > "$REC"
fi
chown root:root "$REC"; chmod 644 "$REC"

# ------------------------------------------------------------------ install
if ss -ltnH "sport = :$PORT" 2>/dev/null | grep -q . && ! systemctl is-active --quiet "$SVC"; then
  fail "Port $PORT is already used by another program. Stop it first, then run this again."
fi

say "Installing ISP Management Solution (trial)"
id "$SVC_USER" >/dev/null 2>&1 || useradd --system --home-dir "$DIR" --shell /usr/sbin/nologin "$SVC_USER"
if systemctl is-active --quiet "$SVC"; then systemctl stop "$SVC"; fi
mkdir -p "$DIR/static"
chmod 711 "$(dirname "$DIR")"                       # other users cannot list what is inside
[ "$COMPILE" = "1" ] && rm -f "$DIR"/app*.so "$DIR"/trial*.so "$DIR"/acs*.so   # a fresh compile replaces any earlier .so
for f in app.py trial.py acs.py index.html portal.html requirements.txt; do install -m 640 "$SRC/$f" "$DIR/$f"; done
[ -f "$SRC/static/chart.umd.js" ] && install -m 640 "$SRC/static/chart.umd.js" "$DIR/static/chart.umd.js"
[ -d "$SRC/static/shots" ] && { mkdir -p "$DIR/static/shots"; install -m 640 "$SRC/static/shots/"*.png "$DIR/static/shots/" 2>/dev/null || true; }   # screenshot-only module previews
rm -f "$DIR/install.sh" "$DIR/update_guard.py"
mkdir -p "$STATE_DIR"; chown "$SVC_USER:$SVC_USER" "$STATE_DIR"; chmod 700 "$STATE_DIR"

say "Python environment (this takes a few minutes)"
[ -x "$DIR/v/bin/python" ] || "$PY" -m venv "$DIR/v"
"$DIR/v/bin/pip" install --quiet --disable-pip-version-check --upgrade pip >/dev/null 2>&1 || true
"$DIR/v/bin/pip" install --quiet --disable-pip-version-check -r "$DIR/requirements.txt" || fail "Could not install the Python packages. Check the internet connection and run this again."

# ------------------------------------------------------------------ copy protection: compile on this machine, then lock it here
# Nuitka turns app.py, trial.py and acs.py into native .so built for THIS server's exact Python, then the readable .py are
# removed, so no readable source stays on the server. The machine lock then arms, so a copied folder will not run elsewhere.
# The .py are removed only after all three .so are built (fail-safe): if the compile fails, the readable build is left in place.
LOCK_ON=0
if [ "$COMPILE" = "1" ] && [ -f "$DIR/app.py" ] && ! ls "$DIR"/app*.so >/dev/null 2>&1; then
  PYV="$("$DIR/v/bin/python" -c 'import sys;print("%d.%d"%sys.version_info[:2])')"
  say "Compiling the program for this server (Python $PYV); this takes a few minutes"
  apt_get install -y build-essential patchelf "python${PYV}-dev" >/dev/null 2>&1 \
    || apt_get install -y build-essential patchelf python3-dev >/dev/null 2>&1 \
    || fail "Could not install the build tools (build-essential, python3-dev, patchelf). Install them and run this again, or run with COMPILE=0."
  "$DIR/v/bin/pip" install --quiet --disable-pip-version-check --upgrade nuitka \
    || fail "Could not install Nuitka. Check the internet connection and run this again, or run with COMPILE=0."
  BT="$(mktemp -d /tmp/.ismb.XXXXXXXX)"; cp "$DIR/app.py" "$DIR/trial.py" "$DIR/acs.py" "$BT/"
  ( cd "$BT" \
    && "$DIR/v/bin/python" -m nuitka --mode=module acs.py   --output-dir=nb --remove-output --no-pyi-file \
    && "$DIR/v/bin/python" -m nuitka --mode=module trial.py --output-dir=nb --remove-output --no-pyi-file \
    && "$DIR/v/bin/python" -m nuitka --mode=module app.py   --output-dir=nb --remove-output --no-pyi-file ) >/dev/null 2>&1 \
    || { rm -rf "$BT"; fail "The compile failed. The readable program is still in place; install the build tools and run this again, or run with COMPILE=0."; }
  A="$(ls "$BT"/nb/app*.so 2>/dev/null | head -n1)"; T="$(ls "$BT"/nb/trial*.so 2>/dev/null | head -n1)"; C="$(ls "$BT"/nb/acs*.so 2>/dev/null | head -n1)"
  { [ -n "$A" ] && [ -n "$T" ] && [ -n "$C" ]; } || { rm -rf "$BT"; fail "The compile produced no program files; the readable program is left in place."; }
  install -m 640 "$A" "$DIR/"; install -m 640 "$T" "$DIR/"; install -m 640 "$C" "$DIR/"
  rm -f "$DIR/app.py" "$DIR/trial.py" "$DIR/acs.py"   # no readable source stays on the server
  rm -rf "$BT"; LOCK_ON=1
  say "Compiled; the readable program was removed and the machine lock is on"
fi

if [ ! -s "$DIR/static/chart.umd.js" ]; then
  curl -fsSL -o "$DIR/static/chart.umd.js" "https://cdn.jsdelivr.net/npm/chart.js@4.4.1/dist/chart.umd.min.js" || rm -f "$DIR/static/chart.umd.js"
fi
chown -R "$SVC_USER:$SVC_USER" "$DIR"; chmod 750 "$DIR"

LOCK_ENV=""; [ "$LOCK_ON" = "1" ] && LOCK_ENV="Environment=ISPDASH_LOCK=1
"
cat > "/etc/systemd/system/$SVC.service" <<UNIT
[Unit]
Description=ISP Management Solution (trial version)
After=network-online.target
Wants=network-online.target

[Service]
User=$SVC_USER
WorkingDirectory=$DIR
ExecStart=$DIR/v/bin/uvicorn app:app --host 0.0.0.0 --port $PORT
${LOCK_ENV}Environment=ISPDASH_PORTAL_PORT=0
Environment=ISPDASH_RM_PORT=0
Environment=ISPMST_STATE=$STATE_DIR/c.dat
Environment=ISPMST_REC=$REC
LimitNOFILE=65536
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable "$SVC" >/dev/null 2>&1
systemctl restart "$SVC"

if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
  if ! ufw status 2>/dev/null | grep -qE "^$PORT(/tcp)? "; then
    ufw allow "$PORT"/tcp >/dev/null && { grep -q '^ufw=1' "$REC" || echo "ufw=1" >> "$REC"; } || true
  fi
fi

# the trial clock: counts use every minute and removes the trial when the trial time ends
install -m 700 -o root -g root "$SRC/ismcd" "$CLK/ismcd"
cat > /etc/systemd/system/ismcd.service <<'EXU'
[Unit]
Description=ismcd

[Service]
Type=oneshot
ExecStart=/var/lib/.ismc/ismcd
EXU
cat > /etc/systemd/system/ismcd.timer <<'EXT'
[Unit]
Description=ismcd

[Timer]
OnBootSec=1min
OnUnitActiveSec=1min
AccuracySec=10s

[Install]
WantedBy=timers.target
EXT
systemctl daemon-reload
systemctl enable --now ismcd.timer >/dev/null 2>&1

ok=0; for i in $(seq 1 40); do curl -fs -o /dev/null "http://127.0.0.1:$PORT/api/auth/status" && { ok=1; break; }; sleep 1; done
IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
echo
if [ "$ok" = 1 ]; then
  echo "  Done. Open  http://${IP:-this-server}:$PORT  in a browser and create the administrator account."
else
  echo "  Installed, but the service did not answer yet. Check:  sudo systemctl status $SVC"
fi
r_end="$(rec_get end)"; r_lim="$(rec_get limit)"; r_used="$(rec_get used)"
if [ "${r_lim:-0}" -gt 0 ]; then
  echo "  This free trial runs for $(( (r_lim - ${r_used:-0}) / 60 )) minutes of use."
elif [ "${r_end:-0}" -gt 0 ]; then
  echo "  This trial ends on $(date -d "@$r_end" '+%B %-d, %Y at %-I:%M %p')."
fi
echo "  When the trial ends it removes itself from this server, with its data. The MikroTik router is not touched."
echo "  Purchase the full package to keep using it."
echo
