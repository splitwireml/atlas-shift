import Foundation
import CryptoKit

func require(_ valid: Bool, _ message: String) {
    if !valid {
        FileHandle.standardError.write(Data("Invalid \(message)\n".utf8))
        exit(1)
    }
}

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let version = CommandLine.arguments[2]
let zipName = "Atlas-Shift-\(version)-macos.zip"
let publicKey = try String(contentsOfFile: "Resources/Sparkle.pub", encoding: .utf8)
    .trimmingCharacters(in: .whitespacesAndNewlines)
let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: publicKey)!)
let feed = try String(contentsOf: dir.appendingPathComponent("appcast.xml"), encoding: .utf8)
let signed = feed.components(separatedBy: "<!-- sparkle-signatures:")
require(signed.count == 2, "feed signature block")
let signature = signed[1].components(separatedBy: "edSignature: ")
require(signature.count == 2, "feed signature")
let bytes = Data(signed[0].utf8)
let sig = Data(base64Encoded: String(signature[1].prefix(while: { !$0.isNewline }))) ?? Data()
require(key.isValidSignature(sig, for: bytes), "feed signature")

let xml = try XMLDocument(data: bytes)
func value(_ path: String) throws -> String {
    let nodes = try xml.nodes(forXPath: "/rss/channel/" + path)
    require(nodes.count == 1, "feed field \(path)")
    return nodes.first?.stringValue ?? ""
}
let info = NSDictionary(contentsOfFile: "Resources/Info.plist")!
require(try value("sparkle:bundleIdentifier") == info["CFBundleIdentifier"] as? String, "bundle ID")
require(try value("item/sparkle:shortVersionString") == version, "release version")
require(try value("item/sparkle:version") == info["CFBundleVersion"] as? String, "build")
require(try value("item/enclosure/@url") ==
    "https://github.com/splitwireml/atlas-shift/releases/download/v\(version)/\(zipName)", "archive URL")
let zip = try Data(contentsOf: dir.appendingPathComponent(zipName), options: .mappedIfSafe)
let zipSignature = Data(base64Encoded: try value("item/enclosure/@sparkle:edSignature")) ?? Data()
require(try value("item/enclosure/@length") == String(zip.count), "archive length")
require(key.isValidSignature(zipSignature, for: zip), "archive signature")
