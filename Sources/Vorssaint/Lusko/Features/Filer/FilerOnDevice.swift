// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer on Strike's on-device model (kind `.strike`). PURE and TEST-LINKED: Foundation and the AI client.
//
// Strike's model has a 4096-token window for prompt and reply together. So when it is the provider, and only then:
//   * a request carries fewer files and less of each (`fit`), and the organize pass goes in stages sooner (its input setting is lowered, and Slice M8 already
//     stages a set that does not fit),
//   * pictures depend on the model Strike has chosen. A text-only model gets none (`picturesAllowed` is false): a picture file is read from the text Filer
//     already makes on this Mac (its recognised text, labels and properties). A model with a vision projector gets the picture itself, one per request and
//     cut down to `pictureSide` so it costs a few hundred tokens of the window (the projector turns every 32 by 32 pixels into one token). It is on this Mac,
//     so no "send pictures" agreement exists for it. Filer's settings say which of the two applies,
//   * no web search or fetch is asked for, and one request runs at a time (the engine has one slot).
// Every number only ever LOWERS what the person set: a setting already lower is kept, and every other provider is untouched.

import Foundation

enum FilerOnDevice {
    /// UTF-8 bytes of a file's text in one read request.
    static let textBytes = 2_400
    /// Characters of a file's record kept (and so carried into the organize request).
    static let recordCharacters = 700
    static let fieldCharacters = 200
    /// Tokens of reply. Strike's provider also caps this at its own limit.
    static let outputTokens = 900
    /// Estimated tokens the organize pass may send in one request before it goes in stages.
    static let organizeInputTokens = 2_200
    static let digestCharacters = 120
    /// Longest side of a picture sent to a vision model. The Qwen3.5 projector spends about one token per 32 by 32 pixels, so 512 pixels is at most
    /// 256 tokens, which leaves room for the prompt, the text Filer reads from the picture and the reply.
    static let pictureSide = LuskoAIStrikeProvider.pictureSide
    static let pictureQuality = LuskoAIStrikeProvider.pictureQuality
    /// UTF-8 bytes of a picture file's text when the picture rides along: the picture takes the window the rest of the text would have had.
    static let pictureTextBytes = 1_200
    /// Files in one describe request of Library's own reading.
    static let describeFiles = 2

    /// Said after the person's own prompts, because a reply that runs past the window is cut off and cannot be read.
    static let briefReading = "Keep the record short: at most 600 characters."
    static let briefOrganizing = "Keep the reply short: give every file a \"why\" of one short sentence, keep the summary to one or two sentences, and repeat nothing. Still fill in every other field the instructions above ask for, the folder included."

    /// The setup a run uses when Strike's model is the provider. `readsPictures`: the model Strike has chosen has a vision projector (asked just now).
    static func fit(_ setup: FilerWorkbenchSetup, readsPictures: Bool = false) -> FilerWorkbenchSetup {
        var next = setup
        next.sendPictures = setup.sendPictures && readsPictures
        if !next.reading.contains(briefReading) { next.reading += (next.reading.isEmpty ? "" : "\n\n") + briefReading }
        if !next.organizing.contains(briefOrganizing) { next.organizing += (next.organizing.isEmpty ? "" : "\n\n") + briefOrganizing }
        next.read.textBytes = min(next.read.textBytes, readsPictures ? pictureTextBytes : textBytes)
        if readsPictures {
            next.read.imageSide = min(next.read.imageSide, pictureSide)
            next.read.imageQuality = min(next.read.imageQuality, pictureQuality)
            next.read.picturesPerRequest = min(next.read.picturesPerRequest, 1)
        }
        next.read.pageImages = 0
        next.read.videoFrames = 0
        next.read.filesPerRequest = 1
        next.read.concurrent = 1
        next.read.recordCharacters = min(next.read.recordCharacters, recordCharacters)
        next.read.fieldCharacters = min(next.read.fieldCharacters, fieldCharacters)
        next.read.maxOutputTokens = min(next.read.maxOutputTokens, outputTokens)
        next.read.webTools = false
        next.organize.inputTokens = min(next.organize.inputTokens, organizeInputTokens)
        next.organize.outputTokens = min(next.organize.outputTokens, outputTokens)
        // The 4096-token window and its tokenizer are known. The general sizing (0.6 tokens a byte, 30% reserve) counts this prompt as more than the window
        // holds, so a run here counts a byte as 0.25 token (what it was before 2784d7be) with a 20% reserve, and the 2,200 input setting is the limit.
        next.organize.tokensPerByte = min(next.organize.tokensPerByte, 0.25)
        next.organize.contextReserve = min(next.organize.contextReserve, 0.2)
        next.organize.digestCharacters = min(next.organize.digestCharacters, digestCharacters)
        next.organize.webTools = false
        return next
    }

    /// Library's own reading (`FilerProviders`) when Strike's model is the text provider.
    static func fit(_ providers: inout FilerProviders, readsPictures: Bool = false) {
        providers.chunk = min(providers.chunk, describeFiles)
        providers.privacy.maxTextBytesPerFile = min(providers.privacy.maxTextBytesPerFile, readsPictures ? pictureTextBytes : textBytes)
        if readsPictures { fitPictures(&providers.privacy) }
    }

    /// The picture size for a vision request that goes to Strike's model, whichever provider reads the text.
    static func fitPictures(_ privacy: inout LuskoAIPrivacy) {
        privacy.imageMaxSide = min(privacy.imageMaxSide, pictureSide)
        privacy.imageJPEGQuality = min(privacy.imageJPEGQuality, pictureQuality)
        privacy.maxTextBytesPerFile = min(privacy.maxTextBytesPerFile, pictureTextBytes)
    }

    /// Whether pictures may go to `provider` right now. Strike's model takes them while the model chosen in Strike has a vision projector; the engine is asked each
    /// time, because the person can change the model while Lusko runs. Any other provider: the rule of `mayReceiveImages`.
    static func mayUsePictures(_ provider: LuskoAIProviderConfig?, engine: LuskoAIStrikeEngine?) -> Bool {
        guard let provider else { return false }
        return provider.mayReceiveImages && (provider.kind != .strike || engine?.chosenModelReadsPictures == true)
    }

    /// The providers a Workbench run uses, with the picture decision made now. Pictures also need the setup's own switch.
    static func providers(read: any LuskoAIProvider, organize: any LuskoAIProvider, setup: FilerWorkbenchSetup, chosen: LuskoAIProviderConfig, engine: LuskoAIStrikeEngine?) -> FilerWorkbenchProviders {
        let onDevice = chosen.kind == .strike
        let allowed = setup.sendPictures && mayUsePictures(chosen, engine: engine)
        let sees = onDevice && engine?.chosenModelReadsPictures == true
        var made = FilerWorkbenchProviders(read: read, organize: organize, picturesAllowed: allowed)
        made.onDevice = onDevice
        made.onDevicePictures = sees
        if onDevice { made.picturesNow = { @Sendable in engine?.chosenModelReadsPictures == true } }
        return made
    }
}
