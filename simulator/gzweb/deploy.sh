#!/bin/bash
# DVD's trimmed gzweb build (upstream: github.com/osrf/gzweb).
# Bundles the web client, builds the gzbridge node addon against the local
# Gazebo install, and converts the local Gazebo models for the browser.
set -e
cd "$(dirname "${BASH_SOURCE[0]}")"

npm install
node_modules/.bin/grunt concat

rm -rf http && mkdir -p http
cp -r gz3d/client http/client
cp gz3d/build/gz3d.gui.js http/client/

(cd gzbridge && ../node_modules/.bin/node-gyp rebuild -d)

mkdir -p http/client/assets
./get_local_models.py http/client/assets
./webify_models_v2.py http/client/assets
