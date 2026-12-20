# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# Lusko's yt-dlp plugin, loaded with --plugin-dirs from the app bundle (LuskoDLHelpers.pluginArguments).
# Brightcove's playback API lists plain-http manifest URLs (manifest.prod.boltdns.net:80) first. Some
# networks, VPNs in particular, stall port 80, and yt-dlp's read timeout on that first manifest is fatal,
# so 9now and every other Brightcove site failed where the browser (https) streamed fine (2026-12-08).
# The same URLs answer on https, so every http source is asked for over https instead.
from yt_dlp.extractor.brightcove import BrightcoveNewIE


class LuskoBrightcoveHttpsIE(BrightcoveNewIE, plugin_name='lusko'):
    def _parse_brightcove_metadata(self, json_data, video_id, *args, **kwargs):
        for source in json_data.get('sources') or []:
            src = source.get('src')
            if isinstance(src, str) and src.startswith('http://'):
                source['src'] = 'https://' + src[len('http://'):]
        return super()._parse_brightcove_metadata(json_data, video_id, *args, **kwargs)
