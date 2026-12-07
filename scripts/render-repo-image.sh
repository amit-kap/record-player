#!/bin/zsh
# Renders docs/repo-image/repo-image.html into the repo image:
#   docs/repo-image/repo-image.png      2560×1280, the README header
#   docs/repo-image/social-preview.jpg  1280×640, GitHub → Settings → Social preview (under 1 MB)
set -euo pipefail
cd "$(dirname "$0")/.."
dir=docs/repo-image
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
"$chrome" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files \
  --force-device-scale-factor=2 --window-size=1280,640 --virtual-time-budget=5000 \
  --screenshot="$PWD/$dir/repo-image.png" "file://$PWD/$dir/repo-image.html" 2>/dev/null
sips -s format jpeg -s formatOptions 88 -z 640 1280 "$dir/repo-image.png" --out "$dir/social-preview.jpg" >/dev/null
ls -l "$dir"/*.png "$dir"/*.jpg
