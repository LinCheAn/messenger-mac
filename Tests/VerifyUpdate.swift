import Foundation
import CryptoKit

enum ValidationError: Error { case invalidUpdate }

let app = Bundle(path: "build.noindex/Messenger.app")!
let key = try Curve25519.Signing.PublicKey(rawRepresentation:
    Data(base64Encoded: app.infoDictionary!["SUPublicEDKey"] as! String)!)
let data = try Data(contentsOf: URL(fileURLWithPath: "build.noindex/feed/appcast.xml"))
let xml = try XMLDocument(data: data)
func field(_ path: String) throws -> String {
    guard let value = try xml.nodes(forXPath: path).first?.stringValue else {
        throw ValidationError.invalidUpdate
    }
    return value
}
let dmg = try Data(contentsOf: URL(fileURLWithPath: "build.noindex/Messenger-arm64.dmg"))
let version = app.infoDictionary!["CFBundleShortVersionString"] as! String
let signature = try field("//enclosure/@*[local-name()='edSignature']")
guard let sig = Data(base64Encoded: signature), key.isValidSignature(sig, for: dmg),
      try field("//enclosure/@length") == String(dmg.count),
      try field("//enclosure/@url") == "https://github.com/LinCheAn/messenger-mac/releases/download/v\(version)/Messenger-arm64.dmg",
      try field("//*[local-name()='version']") == app.infoDictionary!["CFBundleVersion"] as? String,
      try field("//*[local-name()='bundleIdentifier']") == app.bundleIdentifier,
      let marker = data.range(of: Data("<!-- sparkle-signatures:".utf8), options: .backwards),
      let line = String(decoding: data[marker.upperBound...], as: UTF8.self)
        .split(separator: "\n").first(where: { $0.hasPrefix("edSignature: ") }),
      let feedSig = Data(base64Encoded: String(line.dropFirst("edSignature: ".count))),
      key.isValidSignature(feedSig, for: data.prefix(marker.lowerBound))
else { throw ValidationError.invalidUpdate }
print("Verified Sparkle feed and DMG against embedded public key")
