#!/bin/sh
# Builds the app with sample data as a page for a phone's browser: build/web_preview
set -e
cd "$(dirname "$0")"
flutter build web --release --no-web-resources-cdn --no-source-maps -o build/web_preview "$@"
cd build/web_preview
sed -i.bak '/<base href/d' index.html # so it also works from a subfolder
rm -rf index.html.bak flutter.js flutter.js.map .last_build_id flutter_service_worker.js canvaskit/chromium canvaskit/webparagraph canvaskit/skwasm* canvaskit/wimp* canvaskit/*.symbols
