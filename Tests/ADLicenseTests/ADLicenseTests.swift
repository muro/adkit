import ADLicense
import ADLicenseSigner
import ADTestSupport
import Foundation
import Testing

@Suite("ADLicense")
struct ADLicenseTests {
    private let product = "app.twopane.TwoPane"

    private func makeSignedKey(
        product: String? = nil,
        keyID: String = "k1",
        licenseID: String = "lic-001",
        name: String = "Ada Lovelace",
        email: String = "ada@example.com",
        majorVersion: Int? = nil,
        expiresAt: String? = nil,
        privateKey: String
    ) throws -> String {
        let payload = LicensePayload(
            formatVersion: 1,
            product: product ?? self.product,
            keyID: keyID,
            licenseID: licenseID,
            name: name,
            email: email,
            majorVersion: majorVersion,
            expiresAt: expiresAt
        )
        return try LicenseSigner.sign(payload: payload, privateKeyBase64: privateKey)
    }

    @Test func verifiesValidAndLineWrappedKeys() throws {
        let pair = LicenseSigner.generateKeyPair()
        let key = try makeSignedKey(privateKey: pair.privateKeyBase64)
        let policy = LicensePolicy(product: product, publicKeys: ["k1": pair.publicKeyBase64])

        let verified = try LicenseVerifier.verify(rawKey: key, policy: policy).get()
        #expect(verified.payload.name == "Ada Lovelace")
        #expect(verified.payload.email == "ada@example.com")
        #expect(verified.payload.product == product)
        #expect(verified.canonicalKey == key)

        // Wrap with whitespace and CRLF like a copied email.
        let wrapped = "  \r\n" + stride(from: 0, to: key.count, by: 24).map { offset -> String in
            let start = key.index(key.startIndex, offsetBy: offset)
            let end = key.index(start, offsetBy: min(24, key.count - offset))
            return String(key[start..<end])
        }.joined(separator: "\r\n  ") + "\n\t "
        let fromWrapped = try LicenseVerifier.verify(rawKey: wrapped, policy: policy).get()
        #expect(fromWrapped == verified)
    }

    @Test func rejectsTamperedPayloadAndBadSignature() throws {
        let pair = LicenseSigner.generateKeyPair()
        let key = try makeSignedKey(privateKey: pair.privateKeyBase64)
        let policy = LicensePolicy(product: product, publicKeys: ["k1": pair.publicKeyBase64])
        let parts = key.split(separator: ".").map(String.init)
        #expect(parts.count == 3)

        // Tamper payload bytes (flip a byte inside payload while keeping signature).
        var payloadBytes = try #require(Base64URL.decode(parts[1]))
        payloadBytes[0] ^= 0x01
        let tamperedPayload = "LIC1.\(Base64URL.encode(payloadBytes)).\(parts[2])"
        #expect(LicenseVerifier.verify(rawKey: tamperedPayload, policy: policy) == .failure(.invalidSignature))

        // Corrupt signature bytes.
        var sigBytes = try #require(Base64URL.decode(parts[2]))
        sigBytes[0] ^= 0x80
        let badSig = "LIC1.\(parts[1]).\(Base64URL.encode(sigBytes))"
        #expect(LicenseVerifier.verify(rawKey: badSig, policy: policy) == .failure(.invalidSignature))

        // Invalid format prefix.
        #expect(LicenseVerifier.verify(rawKey: "LIC2.\(parts[1]).\(parts[2])", policy: policy) == .failure(.invalidFormat))
    }

    @Test func validatesProductKeyRotationRevocationExpiryAndMajorVersion() throws {
        let key1 = LicenseSigner.generateKeyPair()
        let key2 = LicenseSigner.generateKeyPair()
        let policy = LicensePolicy(
            product: product,
            publicKeys: ["k1": key1.publicKeyBase64, "k2": key2.publicKeyBase64],
            revokedLicenseIDHashes: [LicenseSigner.revocationHash(for: "revoked-99")],
            currentMajorVersion: 2
        )

        // Key rotation: signed with k2 validates cleanly.
        let rotated = try makeSignedKey(keyID: "k2", majorVersion: 2, privateKey: key2.privateKeyBase64)
        #expect((try? LicenseVerifier.verify(rawKey: rotated, policy: policy).get().payload.keyID) == "k2")

        // Key ID mismatch: signed with k1's private key but claims key_id = k2.
        let mismatched = try makeSignedKey(keyID: "k2", privateKey: key1.privateKeyBase64)
        #expect(LicenseVerifier.verify(rawKey: mismatched, policy: policy) == .failure(.keyIDMismatch))

        // Wrong product ID.
        let wrongProd = try makeSignedKey(product: "app.yowah.Yowah", privateKey: key1.privateKeyBase64)
        #expect(LicenseVerifier.verify(rawKey: wrongProd, policy: policy) == .failure(.wrongProduct(expected: product, actual: "app.yowah.Yowah")))

        // Revoked license_id hash.
        let revoked = try makeSignedKey(licenseID: "revoked-99", privateKey: key1.privateKeyBase64)
        #expect(LicenseVerifier.verify(rawKey: revoked, policy: policy) == .failure(.revoked))

        // Upgrade gate on major_version.
        let oldMajor = try makeSignedKey(majorVersion: 1, privateKey: key1.privateKeyBase64)
        #expect(LicenseVerifier.verify(rawKey: oldMajor, policy: policy) == .failure(.upgradeRequired(licensedMajor: 1, requiredMajor: 2)))

        // Perpetual key (expires_at == nil) skips clock checks even far in the future.
        let perpetual = try makeSignedKey(expiresAt: nil, privateKey: key1.privateKeyBase64)
        #expect((try? LicenseVerifier.verify(rawKey: perpetual, policy: policy, now: Date(timeIntervalSince1970: 4_102_444_800)).get()) != nil)

        // Expiring key enforced against `now`.
        let expiring = try makeSignedKey(expiresAt: "2026-06-01T00:00:00Z", privateKey: key1.privateKeyBase64)
        let before = try #require(ISO8601DateFormatter().date(from: "2026-05-31T23:59:59Z"))
        let after = try #require(ISO8601DateFormatter().date(from: "2026-06-01T00:00:00Z"))
        #expect((try? LicenseVerifier.verify(rawKey: expiring, policy: policy, now: before).get()) != nil)
        #expect(LicenseVerifier.verify(rawKey: expiring, policy: policy, now: after) == .failure(.expired))
    }

    @Test func vetsLicenseFilesBeforeReading() throws {
        let sandbox = try TestSandbox(prefix: "ADLicense")
        defer { try? sandbox.cleanup() }
        let pair = LicenseSigner.generateKeyPair()
        let policy = LicensePolicy(product: product, publicKeys: ["k1": pair.publicKeyBase64])

        // Directory rejected.
        #expect(LicenseVerifier.verifyFile(at: sandbox.root, policy: policy) == .failure(.notRegularFile))

        // Missing file rejected.
        #expect(LicenseVerifier.verifyFile(at: sandbox.root.appendingPathComponent("missing.key"), policy: policy) == .failure(.fileNotFound))

        // Oversized file (> 16 KB) rejected before reading.
        let oversized = try sandbox.writeFile("huge.key", content: Data(repeating: 0x41, count: 16 * 1024 + 1))
        #expect(LicenseVerifier.verifyFile(at: oversized, policy: policy) == .failure(.fileTooLarge))

        // Valid regular file succeeds.
        let key = try makeSignedKey(privateKey: pair.privateKeyBase64)
        let validFile = try sandbox.writeText("license.key", text: key + "\n")
        #expect((try? LicenseVerifier.verifyFile(at: validFile, policy: policy).get().payload.licenseID) == "lic-001")
    }

    @Test func trialPromptStateMachineUsesInjectedMonotonicClock() throws {
        let pair = LicenseSigner.generateKeyPair()
        let policy = LicensePolicy(product: product, publicKeys: ["k1": pair.publicKeyBase64])
        let validKey = try makeSignedKey(privateKey: pair.privateKeyBase64)

        var prompt = TrialPrompt(
            theme: .unixPermissions,
            shuffledLabels: ["644", "755", "777"],
            targetSlot: 2,
            startedAt: .milliseconds(1000)
        )

        // While locked (default 0.5s): slots are blocked, prompt has no ticking countdown.
        #expect(prompt.delay == .milliseconds(500))
        #expect(prompt.isLocked(at: .milliseconds(1000)))
        #expect(prompt.remaining(at: .milliseconds(1000)) == .milliseconds(500))
        #expect(prompt.promptText(at: .milliseconds(1000)) == "Click 755 to continue")
        #expect(prompt.selectSlot(2, at: .milliseconds(1200)) == .blockedLocked)
        #expect(!prompt.isDismissed)

        // Backwards timestamp cannot skip the unlock delay.
        #expect(prompt.isLocked(at: .milliseconds(500)))
        #expect(prompt.remaining(at: .milliseconds(500)) == .milliseconds(500))

        // Once unlocked: wrong choice stays open, matching slot dismisses.
        let unlockedAt = Duration.milliseconds(1500)
        #expect(!prompt.isLocked(at: unlockedAt))
        #expect(prompt.promptText(at: unlockedAt) == "Click 755 to continue")
        #expect(prompt.selectSlot(1, at: unlockedAt) == .wrongChoice)
        #expect(prompt.selectSlot(3, at: unlockedAt) == .wrongChoice)
        #expect(!prompt.isDismissed)
        #expect(prompt.selectSlot(2, at: unlockedAt) == .dismissed)
        #expect(prompt.isDismissed)

        // Entering a valid license dismisses immediately even while locked.
        var lockedPrompt = TrialPrompt(
            theme: .httpStatus,
            shuffledLabels: ["200", "404", "418"],
            targetSlot: 3,
            startedAt: .milliseconds(1000),
            delay: .milliseconds(2500)
        )
        #expect(lockedPrompt.submitLicense("LIC1.bad.key", policy: policy) == .failure(.invalidFormat))
        #expect(!lockedPrompt.isDismissed)
        let result = lockedPrompt.submitLicense(validKey, policy: policy)
        #expect((try? result.get().payload.name) == "Ada Lovelace")
        #expect(lockedPrompt.isDismissed)
        #expect(lockedPrompt.verifiedLicense?.canonicalKey == validKey)
    }

    @Test func trialPromptCadenceEnforcesDailyIntervalAndClockRollback() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(TrialPromptCadence.everyLaunch.shouldShow(lastShown: t0, now: t0))
        #expect(TrialPromptCadence.oncePerDay.shouldShow(lastShown: nil, now: t0))
        #expect(!TrialPromptCadence.oncePerDay.shouldShow(lastShown: t0, now: t0.addingTimeInterval(3600)))
        #expect(!TrialPromptCadence.oncePerDay.shouldShow(lastShown: t0, now: t0.addingTimeInterval(24 * 3600 - 1)))
        #expect(TrialPromptCadence.oncePerDay.shouldShow(lastShown: t0, now: t0.addingTimeInterval(24 * 3600)))
        // Clock moved backwards -> still shows.
        #expect(TrialPromptCadence.oncePerDay.shouldShow(lastShown: t0, now: t0.addingTimeInterval(-60)))
    }
}
