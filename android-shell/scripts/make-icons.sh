#!/usr/bin/env bash
# Generates Android launcher icons + splash from the web icons with ImageMagick.
# Prefers icons/android/ic_launcher_foreground.png (adaptive foreground, 432px
# canvas with safe zone) on black; falls back to icons/icon-512.png.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
RES="$HERE/android/app/src/main/res"
IM="magick"; command -v magick >/dev/null || IM="convert"
FG="$ROOT/icons/android/ic_launcher_foreground.png"
FALLBACK="$ROOT/icons/icon-512.png"
declare -A D=( [mdpi]=1 [hdpi]=1.5 [xhdpi]=2 [xxhdpi]=3 [xxxhdpi]=4 )
for d in "${!D[@]}"; do
  s=${D[$d]}
  L=$(python3 -c "print(int(48*$s))")    # legacy icon
  A=$(python3 -c "print(int(108*$s))")   # adaptive layer
  out="$RES/mipmap-$d"; mkdir -p "$out"
  if [[ -f "$FG" ]]; then
    $IM "$FG" -background none -resize ${A}x${A} -gravity center -extent ${A}x${A} "$out/ic_launcher_foreground.png"
    # legacy/round: foreground on black, cropped to the 72/108 visible area
    C=$(python3 -c "print(int(72*$s))")
    $IM -size ${A}x${A} xc:'#000000' "$out/ic_launcher_foreground.png" -composite -gravity center -crop ${C}x${C}+0+0 +repage -resize ${L}x${L} "$out/ic_launcher.png"
  else
    # fallback: full icon scaled into the adaptive safe zone (66/108)
    I=$(python3 -c "print(int(66*$s))")
    $IM "$FALLBACK" -background none -resize ${I}x${I} -gravity center -extent ${A}x${A} "$out/ic_launcher_foreground.png"
    $IM "$FALLBACK" -resize ${L}x${L} "$out/ic_launcher.png"
  fi
  # round legacy icon
  $IM "$out/ic_launcher.png" \( +clone -alpha extract -fill black -colorize 100 -fill white -draw "circle $((L/2)),$((L/2)) $((L/2)),0" \) -alpha off -compose CopyOpacity -composite "$out/ic_launcher_round.png"
done
# Adaptive icon xml with black background colour
mkdir -p "$RES/mipmap-anydpi-v26" "$RES/values"
for n in ic_launcher ic_launcher_round; do
cat > "$RES/mipmap-anydpi-v26/$n.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
    <monochrome android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
XML
done
cat > "$RES/values/ic_launcher_background.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">#000000</color>
</resources>
XML
# Splash logo (Android 12+ splash icon: 288dp canvas, logo inside 192dp circle) -> drawable
SRC="$FG"; [[ -f "$SRC" ]] || SRC="$FALLBACK"
mkdir -p "$RES/drawable-nodpi"
if [[ -f "$FG" ]]; then
  $IM "$FG" -background none -resize 864x864 -gravity center -extent 864x864 "$RES/drawable-nodpi/splash_logo.png"
else
  $IM "$FALLBACK" -background none -resize 480x480 -gravity center -extent 864x864 "$RES/drawable-nodpi/splash_logo.png"
fi
# Remove Capacitor template splash images so only ours is used
find "$RES" -name 'splash.png' -delete || true
echo "icons generated from $( [[ -f "$FG" ]] && echo "$FG" || echo "$FALLBACK")"
