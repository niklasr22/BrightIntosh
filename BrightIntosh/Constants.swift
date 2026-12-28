//
//  Constants.swift
//  BrightIntosh
//
//  Created by Niklas Rousset on 22.09.23.
//

import Carbon
import KeyboardShortcuts
import SwiftUI

struct BrightIntoshUrls {
    static let web = URL(string: "https://brightintosh.de")!
    static let twitter = URL(string: "https://x.com/BrightIntoshApp")!
    static let help = URL(string: "https://brightintosh.de#faq")!
    static let time = URL(string: "https://brightintosh.de/time.php")!
    static let report = URL(string: "https://brightintosh.de/report.php")!
    static let legal = URL(string: "https://brightintosh.de/legal_notice.html")!
}

extension KeyboardShortcuts.Name {
    @MainActor static let toggleBrightIntosh = Self("toggleIncreasedBrightness", default: .init(carbonKeyCode: kVK_ANSI_B, carbonModifiers: (0 | optionKey | cmdKey)))
    @MainActor static let increaseBrightness = Self("increaseBrightness", default: .init(carbonKeyCode: kVK_ANSI_N, carbonModifiers: (0 | optionKey | cmdKey)))
    @MainActor static let decreaseBrightness = Self("decreaseBrightness", default: .init(carbonKeyCode: kVK_ANSI_M, carbonModifiers: (0 | optionKey | cmdKey)))
    @MainActor static let openSettings = Self("openSettings", default: .init(carbonKeyCode: kVK_ANSI_B, carbonModifiers: (0 | optionKey | cmdKey | shiftKey)))
}

let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)!

let supportedDevices = ["MacBookPro18,1", "MacBookPro18,2", "MacBookPro18,3", "MacBookPro18,4", "Mac14,6", "Mac14,10", "Mac14,5", "Mac14,9", "Mac15,7", "Mac15,9", "Mac15,11", "Mac15,6", "Mac15,8", "Mac15,10", "Mac15,3", "Mac16,1", "Mac16,6", "Mac16,8", "Mac16,7", "Mac16,5", "Mac17,2", "Mac17,6", "Mac17,8", "Mac17,7", "Mac17,9", "Mac18,1", "Mac17,11", "Mac17,13", "Mac17,10", "Mac17,12"]
#if DEBUG
let externalXdrDisplays = ["Pro Display XDR", "Studio Display XDR", "C34H89x"]
#else
let externalXdrDisplays = ["Pro Display XDR", "Studio Display XDR"]
#endif
let sdr600nitsDevices = ["Mac15,3", "Mac15,6", "Mac15,7", "Mac15,8", "Mac15,9", "Mac15,10", "Mac15,11", "Mac16,1", "Mac16,6", "Mac16,8", "Mac16,7", "Mac16,5", "Mac17,2", "Mac17,6", "Mac17,8", "Mac17,7", "Mac17,9", "Mac18,1", "Mac17,11", "Mac17,13", "Mac17,10", "Mac17,12"]
#if DEBUG
let proledDevices = ["Mac17,11", "Mac17,13", "Mac17,10", "Mac17,12", "Mac16,8"]
#else
let proledDevices = ["Mac17,11", "Mac17,13", "Mac17,10", "Mac17,12"]
#endif

/// XDR presets report a potential EDR of 16; presets that limit HDR headroom report much lower
/// values (such as ~5) and will not engage extended headroom for a trigger layer.
let limitedPresetPotentialEdrThreshold: CGFloat = 8

struct Acknowledgment: Identifiable {
    let id = UUID()
    let title: String
    let text: String
}

private let keyboardShortcutsAcknowledgement = Acknowledgment(title: "KeyboardShortcuts", text: """
MIT License

Copyright (c) Sindre Sorhus <sindresorhus@gmail.com> (https://sindresorhus.com)

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
"""
)

let acknowledgments: [Acknowledgment] = [
    keyboardShortcutsAcknowledgement
]
