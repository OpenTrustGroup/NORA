# SPDX-License-Identifier: BSD-3-Clause

# Copyright 2026 Open Trust Group. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Sourced with ROOT set to the checkout: the line it is, by the manifest
# its .jiri_manifest imports (README.md). NORA_LINE is NORA, or NORA-dev
# for an import of manifest/NORA-dev; NORA_LINE_SUFFIX is "" or "-dev",
# for the files the lines keep apart (ASSETS.sha256 and buildtools.ensure).
if grep -q 'manifest="manifest/NORA-dev"' "$ROOT/.jiri_manifest" 2>/dev/null; then
  NORA_LINE=NORA-dev; NORA_LINE_SUFFIX=-dev
else
  NORA_LINE=NORA; NORA_LINE_SUFFIX=
fi
