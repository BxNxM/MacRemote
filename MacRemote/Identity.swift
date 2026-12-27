import CryptoKit
import Foundation
import X509

/// The certificate that lets a phone recognise this Mac.
///
/// A small certificate authority, limited to this Mac's name, signs one server certificate.
/// Its key is never saved, so nothing on the Mac can vouch for another website.
struct Identity: Sendable {
    let host: String
    /// Public. The phone installs this file.
    let authorityFile: URL
    /// Private. The server certificate and its key.
    let serverFile: URL

    /// iOS rejects certificates that are valid for longer.
    private static let lifetime: TimeInterval = 825 * 86_400
    private static let renewBefore: TimeInterval = 30 * 86_400

    /// Uses the saved certificate, or makes a new one if the Mac was renamed or it expires soon.
    static func loadOrCreate(host: String, in folder: URL, now: Date = .now) throws -> Identity {
        let identity = Identity(
            host: host,
            authorityFile: folder.appendingPathComponent("MacRemote Certificate.crt"),
            serverFile: folder.appendingPathComponent("server.pem"))
        if !identity.isUsable(at: now) { try identity.create(at: now) }
        return identity
    }

    private func isUsable(at now: Date) -> Bool {
        guard FileManager.default.fileExists(atPath: serverFile.path),
              let pem = try? String(contentsOf: authorityFile, encoding: .utf8),
              let authority = try? Certificate(pemEncoded: pem),
              let limits = try? authority.extensions.nameConstraints
        else { return false }
        return limits.permittedDNSDomains.contains(host)
            && authority.notValidAfter > now.addingTimeInterval(Self.renewBefore)
    }

    private func create(at now: Date) throws {
        let start = now.addingTimeInterval(-3600)  // the phone's clock may be slightly behind
        let end = start.addingTimeInterval(Self.lifetime)

        let authorityKey = Certificate.PrivateKey(P256.Signing.PrivateKey())
        let authorityName = try DistinguishedName { CommonName("MacRemote on \(host)") }
        let authority = try Certificate(
            version: .v3, serialNumber: .init(), publicKey: authorityKey.publicKey,
            notValidBefore: start, notValidAfter: end,
            issuer: authorityName, subject: authorityName,
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                Critical(BasicConstraints.isCertificateAuthority(maxPathLength: 0))
                Critical(KeyUsage(keyCertSign: true))
                Critical(NameConstraints(permittedDNSDomains: [host]))
                SubjectKeyIdentifier(hash: authorityKey.publicKey)
            },
            issuerPrivateKey: authorityKey)

        let serverKey = P256.Signing.PrivateKey()
        let server = try Certificate(
            version: .v3, serialNumber: .init(), publicKey: .init(serverKey.publicKey),
            notValidBefore: start, notValidAfter: end,
            issuer: authorityName, subject: DistinguishedName { CommonName(host) },
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                Critical(BasicConstraints.notCertificateAuthority)
                Critical(KeyUsage(digitalSignature: true))
                try ExtendedKeyUsage([.serverAuth])
                SubjectAlternativeNames([.dnsName(host)])
            },
            issuerPrivateKey: authorityKey)

        // The server file is removed first and written last, so that the two always match.
        try? FileManager.default.removeItem(at: serverFile)
        try authority.serializeAsPEM().pemString.write(to: authorityFile, atomically: true, encoding: .utf8)
        try (server.serializeAsPEM().pemString + "\n" + serverKey.pemRepresentation)
            .write(to: serverFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: serverFile.path)
    }
}
