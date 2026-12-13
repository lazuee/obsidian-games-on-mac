#!/bin/bash
# Build-time cache: content-addressed, with optional local seed. Use unique
# temporary files so separate component builds may fetch the same input safely.
# Call directly, not in $(...): Bash 3.2 disables errexit in substitutions.
fetch_archive() {
  local url=$1 sha=$2 seed=${3:-} dir="$OG_DOWNLOADS/$2" file
  FETCHED=
  file="$dir/${url##*/}"
  if [ ! -f "$file" ] || [ "$(sha256 "$file")" != "$sha" ]; then
    mkdir -p "$dir" || return 1
    (
      local tmp
      tmp=$(mktemp "$file.part.XXXXXXXX") || exit 1
      trap 'rm -f "$tmp"' EXIT
      if [ -f "$seed" ] && [ "$(sha256 "$seed")" = "$sha" ]; then
        cp "$seed" "$tmp" || exit 1
      else
        echo "Downloading $url" >&2
        curl -fL --progress-bar -o "$tmp" "$url" || exit 1
      fi
      if [ "$(sha256 "$tmp")" != "$sha" ]; then
        echo "Checksum mismatch for $url" >&2
        exit 1
      fi
      mv -f "$tmp" "$file" || exit 1
    ) || return 1
  fi
  FETCHED=$file
}

# Runtime engine download: unlike the build cache this is resumable, accepts
# manual downloads by filename, and reports progress and errors to the app.
# fetch_engine <url> <sha256> <size> <label> [<second url>]: verified download into the cache; sets
# FETCHED. A file of that name already in the cache is used if its checksum is right (one
# downloaded by hand, e.g. in a browser, works too). Up to FETCH_TRIES attempts at <url>, then,
# if that did not bring the file (anything but a full disk), FETCH_SECOND_TRIES at <second url>
# (the engine through GitHub's API, Accept: application/octet-stream: the same file at another
# signed address, which gets around a damaged copy on the way). An attempt that stops early (a
# dropped connection, a stall: under 10 KB/s for a minute) is resumed where it stopped; one
# that brought something else than the file (more than its size, or not an xz archive: a
# captive portal's or a proxy's page) starts over. Each attempt is logged (curl's status, the
# HTTP code, the size; the first bytes if they are not an archive; the checksum), and the
# message says what went wrong, with what arrived, and what to do. (curl alone reports success
# for a page sent with HTTP 200 and for a transfer without a length that breaks off: both used
# to end in "damaged (checksum mismatch)" with nothing in the log.) An incomplete download stays
# for the next try.
is_xz() { [ "$(head -c 6 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = fd377a585a00 ]; }
mb() { echo $((($1 + 524288) / 1048576)); }

# fetch_source <url> <tries> [<header>]: attempts at <url> into $f.part (fetch_engine's locals f, sha,
# size, label, dir); sets OUT: ok ($f.part is the file, verified), empty, page (a web page),
# notfile (something else), stopped (an incomplete archive, kept), wrong (another file of the
# size or bigger), and GOT, CURL_RC, START, ACTUAL
fetch_source() {
  local url=$1 tries=$2 hdr=${3:-} try pid http info="$dir/.curl-info" h=()
  [ -z "$hdr" ] || h=(-H "$hdr")
  CURL_RC=0 GOT=0 START="" ACTUAL=""
  for try in $(seq 1 "$tries"); do
    # a partial download is resumed only if it is the start of the archive
    if [ -f "$f.part" ]; then
      GOT=$(stat -f %z "$f.part")
      if [ "$GOT" -gt "$size" ] || ! is_xz "$f.part"; then
        log "attempt $try: the partial download ($GOT bytes) is not the start of the file; starting over"
        rm -f "$f.part"
      elif [ "$GOT" -eq "$size" ]; then
        break
      else
        log "attempt $try: resuming at $GOT of $size bytes"
      fi
    fi
    CURL_RC=0
    curl -fsSL --connect-timeout 20 --speed-limit 10240 --speed-time 60 -C - ${h[@]+"${h[@]}"} \
      -w '%{http_code}' -o "$f.part" "$url" >"$info" 2>>"$OG_LOGFILE" &
    pid=$!
    FETCH_PID=$pid
    while kill -0 "$pid" 2>/dev/null; do
      echo "@progress $label $(stat -f %z "$f.part" 2>/dev/null || echo 0) $size"
      sleep 1
    done
    wait "$pid" || CURL_RC=$?
    FETCH_PID=
    GOT=$(stat -f %z "$f.part" 2>/dev/null || echo 0)
    http=$(cat "$info" 2>/dev/null || true)
    log "attempt $try: curl status $CURL_RC, HTTP ${http:-none}, $GOT of $size bytes"
    case "$CURL_RC" in
      23) rm -f "$f.part" "$info"; die "Not enough free disk space for the $label download ($(mb "$size") MB). Free some space and try again." ;;
      33) log "attempt $try: the server can't resume; starting over"; rm -f "$f.part"; GOT=0; continue ;;
    esac
    if [ ! -s "$f.part" ]; then
      # nothing arrived (no connection, a timeout, a server error): try again, unless the
      # server said the file isn't there (HTTP 4xx)
      case "$http" in 4??) break ;; esac
    else
      [ "$GOT" -lt "$size" ] && is_xz "$f.part" || break   # complete, or not the file: judged below
    fi
    [ "$try" -eq "$tries" ] || sleep 2
  done
  rm -f "$info"
  if [ ! -s "$f.part" ]; then
    rm -f "$f.part"; OUT=empty
  elif ! is_xz "$f.part"; then
    START=$(head -c 200 "$f.part" | LC_ALL=C tr -c '[:print:]' ' ' | tr -s ' ')
    log "not the file: $GOT bytes starting with: $START"
    rm -f "$f.part"
    case "$START" in *[Hh][Tt][Mm][Ll]*|*'<?xml'*) OUT=page ;; *) OUT=notfile ;; esac
  elif [ "$GOT" -lt "$size" ]; then
    OUT=stopped
  else
    ACTUAL=$(sha256 "$f.part")
    if [ "$GOT" -eq "$size" ] && [ "$ACTUAL" = "$sha" ]; then
      OUT=ok
    else
      log "not the expected file: $GOT bytes (expected $size), sha256 $ACTUAL (expected $sha)"
      rm -f "$f.part"; OUT=wrong
    fi
  fi
}

fetch_engine() {
  local url=$1 sha=$2 size=$3 label=$4 second=${5:-} dir="$OG_DOWNLOADS" f manual
  f="$dir/$(basename "$url")"
  FETCHED=
  if [ -f "$f" ] && [ "$(sha256 "$f")" = "$sha" ]; then
    FETCHED=$f
    say "$label: using the verified download in the cache"
    return
  fi

  acquire_lock "$dir/.engine.lock" || die "Another engine download is running, or the cache is not writable."
  if [ -f "$f" ]; then log "$f in the cache is not the expected file (sha256 $(sha256 "$f")); downloading it again"; fi
  say "Downloading $label from $url"
  fetch_source "$url" "$FETCH_TRIES"
  if [ "$OUT" != ok ] && [ -n "$second" ]; then
    say "The download from $url did not bring the file ($OUT); trying GitHub's other address for it, $second"
    fetch_source "$second" "$FETCH_SECOND_TRIES" "Accept: application/octet-stream"
  fi
  echo "@progress $label $GOT $size"
  manual="Or download $url in your browser, put the file into $dir and click Update again."
  case "$OUT" in
    ok)
      mv -f "$f.part" "$f" || die "Failed to publish $f."
      FETCHED=$f
      log "verified $f (sha256 $sha)"
      return ;;
    empty)
      die "The download of $label failed (curl status $CURL_RC). Check your internet connection and try again. $manual" ;;
    page)
      die "The download of $label brought a web page instead of the file. A captive portal (hotel or public Wi-Fi), a proxy, a VPN or a content filter is in the way: log in to the network or turn it off, then try again. $manual" ;;
    notfile)
      die "The download of $label brought something else than the file ($(mb "$GOT") MB, not an archive). A proxy, VPN or content filter may be in the way. Try again. $manual" ;;
    stopped)
      die "The download of $label stopped at $(mb "$GOT") of $(mb "$size") MB (curl status $CURL_RC). Check your internet connection and click Update again: it continues where it stopped. $manual" ;;
    wrong)
      die "The download of $label is not the expected file: got $(mb "$GOT") MB of $(mb "$size") MB, sha256 ${ACTUAL:0:12}… (expected ${sha:0:12}…), also through GitHub's second address. Something on the way changes it (a proxy, VPN, antivirus or content filter). $manual" ;;
  esac
}
