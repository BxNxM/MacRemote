import CryptoKit
import Foundation
import X509

/// The certificates that let a phone recognise this Mac.
///
/// A phone trusts the certificate authority once. The authority then signs a new server
/// certificate whenever one is needed, so the phone never has to trust anything again.
/// It is limited to names ending in ".local", so it cannot vouch for a website.
struct Identity: Sendable {
    let host: String
    /// Public. The phone installs this file.
    let authorityFile: URL
    /// Private. The server certificate and its key.
    let serverFile: URL

    private static let day: TimeInterval = 86_400
    private static let authorityLifetime = 20 * 365 * day
    /// iOS rejects server certificates that are valid for longer.
    private static let serverLifetime = 825 * day
    /// Early, because the check only runs when MacRemote is switched on.
    private static let renewBefore = 365 * day

    /// Uses what is saved, and makes only what is missing, expiring or for another name.
    static func loadOrCreate(host: String, in folder: URL, now: Date = .now) throws -> Identity {
        let identity = Identity(
            host: host,
            authorityFile: folder.appendingPathComponent("MacRemote Certificate.crt"),
            serverFile: folder.appendingPathComponent("server.pem"))
        let keyFile = folder.appendingPathComponent("authority.key")
        let authority = try identity.loadAuthority(keyFile: keyFile, now: now)
            ?? identity.createAuthority(keyFile: keyFile, now: now)
        if !identity.hasServerCertificate(from: authority.certificate, now: now) {
            try identity.createServerCertificate(from: authority, now: now)
        }
        return identity
    }

    // MARK: - Authority

    private typealias Authority = (certificate: Certificate, key: Certificate.PrivateKey)

    private func loadAuthority(keyFile: URL, now: Date) -> Authority? {
        guard let key = try? Self.loadKey(keyFile),
              let pem = try? String(contentsOf: authorityFile, encoding: .utf8),
              let certificate = try? Certificate(pemEncoded: pem),
              certificate.publicKey == key.publicKey,
              certificate.notValidAfter > now.addingTimeInterval(Self.serverLifetime)
        else { return nil }
        return (certificate, key)
    }

    private func createAuthority(keyFile: URL, now: Date) throws -> Authority {
        let key = try Self.createKey(keyFile)
        let name = try DistinguishedName { CommonName("MacRemote on \(host)") }
        let start = Self.start(now)
        let certificate = try Certificate(
            version: .v3, serialNumber: .init(), publicKey: key.publicKey,
            notValidBefore: start, notValidAfter: start.addingTimeInterval(Self.authorityLifetime),
            issuer: name, subject: name,
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                Critical(BasicConstraints.isCertificateAuthority(maxPathLength: 0))
                Critical(KeyUsage(keyCertSign: true))
                Critical(NameConstraints(permittedDNSDomains: ["local"]))
                SubjectKeyIdentifier(hash: key.publicKey)
            },
            issuerPrivateKey: key)
        try certificate.serializeAsPEM().pemString.write(to: authorityFile, atomically: true, encoding: .utf8)
        return (certificate, key)
    }

    /// The Secure Enclave keeps the key inside this Mac: the file is useless anywhere else.
    /// Macs without one get an ordinary key in the app's private folder.
    private static func createKey(_ file: URL) throws -> Certificate.PrivateKey {
        if SecureEnclave.isAvailable {
            let key = try SecureEnclave.P256.Signing.PrivateKey()
            try writePrivately(key.dataRepresentation, to: file)
            return .init(key)
        }
        let key = P256.Signing.PrivateKey()
        try writePrivately(key.rawRepresentation, to: file)
        return .init(key)
    }

    private static func loadKey(_ file: URL) throws -> Certificate.PrivateKey {
        let data = try Data(contentsOf: file)
        return SecureEnclave.isAvailable
            ? .init(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: data))
            : .init(try P256.Signing.PrivateKey(rawRepresentation: data))
    }

    // MARK: - Server certificate

    private func hasServerCertificate(from authority: Certificate, now: Date) -> Bool {
        guard let pem = try? String(contentsOf: serverFile, encoding: .utf8),
              let end = pem.range(of: "-----END CERTIFICATE-----"),
              let server = try? Certificate(pemEncoded: String(pem[..<end.upperBound])),
              let names = try? server.extensions.subjectAlternativeNames
        else { return false }
        return names.contains(.dnsName(host))
            && server.notValidAfter > now.addingTimeInterval(Self.renewBefore)
            && authority.publicKey.isValidSignature(server.signature, for: server)
    }

    private func createServerCertificate(from authority: Authority, now: Date) throws {
        let key = P256.Signing.PrivateKey()
        let start = Self.start(now)
        let certificate = try Certificate(
            version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
            notValidBefore: start, notValidAfter: start.addingTimeInterval(Self.serverLifetime),
            issuer: authority.certificate.subject, subject: DistinguishedName { CommonName(host) },
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                Critical(BasicConstraints.notCertificateAuthority)
                Critical(KeyUsage(digitalSignature: true))
                try ExtendedKeyUsage([.serverAuth])
                SubjectAlternativeNames([.dnsName(host)])
                AuthorityKeyIdentifier(
                    keyIdentifier: SubjectKeyIdentifier(hash: authority.key.publicKey).keyIdentifier)
            },
            issuerPrivateKey: authority.key)
        let pem = try certificate.serializeAsPEM().pemString + "\n" + key.pemRepresentation
        try Self.writePrivately(Data(pem.utf8), to: serverFile)
    }

    // MARK: - Helpers

    /// The phone's clock may be slightly behind.
    private static func start(_ now: Date) -> Date { now.addingTimeInterval(-3600) }

    private static func writePrivately(_ data: Data, to file: URL) throws {
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
