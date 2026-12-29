// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Checking abc.com…" (WEB-PORTAL-REDESIGN §6.3): fetches the address once, without cookies, to learn the site's
// name and logo before anything is written. APP-ONLY (Live/); what it reads and in which order is decided by
// `LuskoWebSiteMetadata`, which is test-linked.
//
// A plain fetch rather than a throwaway web view: it needs no window and no WebContent process. Any HTTP answer counts
// as an answer (a 403 from a bot wall is still a site); only no answer within 8 s is a failure.
//
// What a page can make this do is bounded: only http(s) is fetched (`LuskoWebSiteMetadata.isFetchable`), at most
// 1 MB of the page (the head is at the top), 256 KB of manifest and 1 MB per icon, and an icon is decoded only as a
// thumbnail of at most 256 px, never at the size it claims.

import Foundation
import ImageIO
import UniformTypeIdentifiers

enum LuskoWebSiteCheck {
    static let timeout: TimeInterval = 8
    /// Edge of the stored logo: sharp at 18 pt on a Retina menu bar and at 30 pt on the settings row.
    static let logoSide = 64
    static let pageLimit = 1_048_576
    static let manifestLimit = 262_144
    static let iconLimit = 1_048_576
    static let thumbnailMaxPixels = 256

    static func run(_ url: URL) async -> LuskoWebSiteCheckResult? {
        guard LuskoWebSiteMetadata.isFetchable(url) else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.httpAdditionalHeaders = [
            "User-Agent": LuskoUserAgentChoice.safari.stringValue ?? "",
            "Accept": "text/html,application/xhtml+xml,*/*;q=0.8",
        ]
        let session = URLSession(configuration: configuration, delegate: LuskoWebRedirectGuard(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        // The page: the first megabyte is plenty, the rest is cut off rather than refused.
        guard let (data, response) = await fetch(url, in: session, limit: pageLimit, truncate: true) else { return nil }
        let base = LuskoWebSiteMetadata.checkBase(typed: url, final: response.url)
        let html = String(decoding: data, as: UTF8.self)
        let page = LuskoWebSiteMetadata.parsePage(html, baseURL: base)
        var manifest: LuskoWebSiteMetadata.Manifest?
        if let manifestURL = page.manifestURL, LuskoWebSiteMetadata.mayRedirect(from: base, to: manifestURL),
           let (manifestData, _) = await fetch(manifestURL, in: session, limit: manifestLimit, truncate: false) {
            manifest = LuskoWebSiteMetadata.parseManifest(manifestData, baseURL: manifestURL)
        }
        let host = url.host() ?? base.host() ?? ""
        let name = LuskoWebSiteMetadata.name(manifest: manifest, page: page, host: host)

        var logo: Data?
        for candidate in LuskoWebSiteMetadata.iconsToFetch(page: page, manifest: manifest, siteURL: base) {
            guard let (iconData, iconResponse) = await fetch(candidate, in: session, limit: iconLimit, truncate: false),
                  (iconResponse as? HTTPURLResponse).map({ $0.statusCode < 400 }) ?? true,
                  let scaled = scaledPNG(iconData) else { continue }
            logo = scaled
            break
        }
        return LuskoWebSiteCheckResult(name: name, iconData: logo)
    }

    /// Reads at most `limit` bytes. Over the limit, `truncate` keeps the first `limit` bytes; otherwise the whole
    /// response is refused. A declared length over the limit is refused before a byte is read.
    private static func fetch(_ url: URL, in session: URLSession, limit: Int,
                              truncate: Bool) async -> (Data, URLResponse)? {
        guard LuskoWebSiteMetadata.isFetchable(url),
              let (bytes, response) = try? await session.bytes(from: url) else { return nil }
        if !truncate, response.expectedContentLength > Int64(limit) {
            bytes.task.cancel()
            return nil
        }
        var data = Data()
        data.reserveCapacity(min(max(Int(response.expectedContentLength), 0), limit))
        do {
            for try await byte in bytes {
                if data.count == limit {
                    bytes.task.cancel()
                    return truncate ? (data, response) : nil
                }
                data.append(byte)
            }
        } catch {
            return truncate && !data.isEmpty ? (data, response) : nil
        }
        return (data, response)
    }

    /// No side over 4096 px and no more than 16 million pixels.
    static func isAcceptableIconSize(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= 4096 && height <= 4096 && width * height <= 16_000_000
    }

    /// The logo as a `logoSide` px PNG, so it fits the icon cache whatever the site served. ImageIO decodes only a
    /// thumbnail (at most `thumbnailMaxPixels`), so a huge or hostile image is never decoded at full size.
    static func scaledPNG(_ data: Data) -> Data? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixels,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              CGImageSourceGetCount(source) > 0,
              // The declared size, read from the header before any pixel is decoded: refuse a decompression bomb.
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              isAcceptableIconSize(width: pixelWidth, height: pixelHeight),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions),
              thumbnail.width >= 8, thumbnail.height >= 8,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: logoSide, height: logoSide, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        // Fit, centred: a wide logo is not squashed.
        let scale = Double(logoSide) / Double(max(thumbnail.width, thumbnail.height))
        let width = Double(thumbnail.width) * scale
        let height = Double(thumbnail.height) * scale
        context.draw(thumbnail, in: CGRect(x: (Double(logoSide) - width) / 2, y: (Double(logoSide) - height) / 2,
                                           width: width, height: height))
        guard let image = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData,
                                                                 UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
