#!/bin/bash
set -euo pipefail

npx changeset version
npm install --package-lock-only
version=$(jq -r .version package.json)
sed -i.bak "s/^__version__ = .*/__version__ = \"${version}\"/" slack_discovery_sdk/version.py
rm slack_discovery_sdk/version.py.bak
