// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H7 (docs/lusko/WPH-CLOUD-MOUNT.md §11 H7, §19): Box, Backblaze B2, pCloud
// and FTP providers. Run with `./build.sh --test-suite=lusko-cloud-mount`; called from
// `LuskoCloudMountTests.run`.
//
// Every expectation is a hardcoded value. The mutation that turns each test red is
// recorded in §19.6.

import Foundation

enum LuskoCloudH7Tests {
    static func run(_ suite: TestSuite) {
        suite.run("H7Providers.testH7ProvidersAreInTheTableWithTheirRcloneNames") { testTableNames(suite) }
        suite.run("H7Providers.testBoxAndPCloudAuthorizeHostsAreExact") { testOAuthHosts(suite) }
        suite.run("H7Providers.testB2SecretsAreSecretAndNothingElse") { testB2Fields(suite) }
        suite.run("H7Providers.testFTPFieldsAndSecretFlags") { testFTPFields(suite) }
        suite.run("H7Forms.testFTPPortIsAPortNumber") { testFTPPort(suite) }
        suite.run("H7Forms.testFTPTLSChoiceIsOneOfThree") { testFTPTLSChoice(suite) }
        suite.run("H7Forms.testFTPHostAndUserValidation") { testFTPHostUser(suite) }
        suite.run("H7Forms.testFTPTLSMapsToRcloneOptions") { testFTPTLSParameters(suite) }
        suite.run("H7Forms.testB2RequiresBothSecrets") { testB2Required(suite) }
        suite.run("H7Forms.testFTPRequiresHostNotPassword") { testFTPRequiresHost(suite) }
    }

    private static func input(_ kind: LuskoCloudProviderKind, _ fields: [String: String]) -> LuskoCloudSetupInput {
        LuskoCloudSetupInput(kind: kind, label: "Test", fields: fields)
    }

    private static func testTableNames(_ suite: TestSuite) {
        let name = "H7Providers.testH7ProvidersAreInTheTableWithTheirRcloneNames"
        let expected: [(LuskoCloudProviderKind, String, String)] = [
            (.box, "box", "Box"), (.pcloud, "pcloud", "pCloud"),
            (.b2, "b2", "Backblaze B2"), (.ftp, "ftp", "FTP"),
        ]
        for (kind, rclone, title) in expected {
            let provider = LuskoCloudProviders.provider(for: kind)
            suite.expect(provider.rcloneType == rclone && provider.title == title,
                         "\(name): \(kind.rawValue) is \(rclone) titled \(title): got \(provider.rcloneType) \(provider.title)")
        }
        // Exactly the v1 six, the H7 four and the MEGA row (WP-H/MEGA M3): nothing else was added.
        suite.expect(LuskoCloudProviders.all.count == 11, "\(name): eleven providers, got \(LuskoCloudProviders.all.count)")
        // MEGA is a `webdav` remote that points at the SDK's local server, so it shares that rclone
        // name with the WebDAV row on purpose. Every other provider has its own.
        let others = LuskoCloudProviders.all.filter { $0.kind != .mega }
        suite.expect(others.count == 10 && Set(others.map(\.rcloneType)).count == 10,
                     "\(name): rclone names are unique apart from MEGA")
        suite.expect(LuskoCloudProviders.provider(for: .mega).rcloneType == "webdav", "\(name): MEGA is the one that reuses webdav")
    }

    private static func testOAuthHosts(_ suite: TestSuite) {
        let name = "H7Providers.testBoxAndPCloudAuthorizeHostsAreExact"
        let box = URL(string: "https://app.box.com/api/oauth2/authorize?client_id=x")!
        suite.expect(LuskoCloudProviders.isAllowedOAuthURL(box, for: .box), "\(name): Box's authorize host is allowed")
        let boxSpoof = URL(string: "https://app.box.com.evil.example/api/oauth2/authorize")!
        suite.expect(!LuskoCloudProviders.isAllowedOAuthURL(boxSpoof, for: .box), "\(name): Box lookalike refused")
        let boxAPI = URL(string: "https://api.box.com/oauth2/token")!
        suite.expect(!LuskoCloudProviders.isAllowedOAuthURL(boxAPI, for: .box),
                     "\(name): Box's token host is not a sign-in page")
        let pcloud = URL(string: "https://my.pcloud.com/oauth2/authorize?client_id=x")!
        suite.expect(LuskoCloudProviders.isAllowedOAuthURL(pcloud, for: .pcloud), "\(name): pCloud's authorize host is allowed")
        let pcloudSpoof = URL(string: "https://my.pcloud.com.evil.example/oauth2/authorize")!
        suite.expect(!LuskoCloudProviders.isAllowedOAuthURL(pcloudSpoof, for: .pcloud), "\(name): pCloud lookalike refused")
        suite.expect(!LuskoCloudProviders.isAllowedOAuthURL(pcloud, for: .box), "\(name): pCloud's host is refused for Box")
        suite.expect(!LuskoCloudProviders.isAllowedOAuthURL(box, for: .pcloud), "\(name): Box's host is refused for pCloud")
    }

    private static func testB2Fields(_ suite: TestSuite) {
        let name = "H7Providers.testB2SecretsAreSecretAndNothingElse"
        guard case .form(let fields) = LuskoCloudProviders.provider(for: .b2).auth else {
            return suite.expect(false, "\(name): B2 is a form provider")
        }
        suite.expect(fields.map(\.key) == ["account", "key"], "\(name): keys are account and key, got \(fields.map(\.key))")
        suite.expect(fields.allSatisfy { $0.isSecret && $0.isRequired }, "\(name): both are secret and required")
    }

    private static func testFTPFields(_ suite: TestSuite) {
        let name = "H7Providers.testFTPFieldsAndSecretFlags"
        guard case .form(let fields) = LuskoCloudProviders.provider(for: .ftp).auth else {
            return suite.expect(false, "\(name): FTP is a form provider")
        }
        suite.expect(fields.map(\.key) == ["host", "port", "user", "pass", "tls"],
                     "\(name): keys, got \(fields.map(\.key))")
        suite.expect(fields.filter(\.isSecret).map(\.key) == ["pass"], "\(name): only the password is secret")
        suite.expect(fields.filter(\.isRequired).map(\.key) == ["host"], "\(name): only the host is required")
    }

    private static func testFTPPort(_ suite: TestSuite) {
        let name = "H7Forms.testFTPPortIsAPortNumber"
        let base = ["host": "ftp.example.com"]
        func issues(_ port: String) -> [LuskoCloudFormIssue] {
            LuskoCloudSetupForm.validate(input(.ftp, base.merging(["port": port]) { $1 }), existingCount: 0)
        }
        suite.expect(issues("21").isEmpty, "\(name): 21 is valid")
        suite.expect(issues("65535").isEmpty, "\(name): 65535 is valid")
        suite.expect(issues("1").isEmpty, "\(name): 1 is valid")
        suite.expect(issues("0") == [.fieldInvalid("port")], "\(name): 0 is refused, got \(issues("0"))")
        suite.expect(issues("65536") == [.fieldInvalid("port")], "\(name): 65536 is refused")
        suite.expect(issues("21x") == [.fieldInvalid("port")], "\(name): trailing text is refused")
        suite.expect(issues("-1") == [.fieldInvalid("port")], "\(name): a sign is refused")
    }

    private static func testFTPTLSChoice(_ suite: TestSuite) {
        let name = "H7Forms.testFTPTLSChoiceIsOneOfThree"
        func issues(_ tls: String) -> [LuskoCloudFormIssue] {
            LuskoCloudSetupForm.validate(input(.ftp, ["host": "ftp.example.com", "tls": tls]), existingCount: 0)
        }
        for choice in ["off", "explicit", "implicit"] {
            suite.expect(issues(choice).isEmpty, "\(name): \(choice) is valid")
        }
        suite.expect(issues("true") == [.fieldInvalid("tls")], "\(name): a boolean string is refused")
        suite.expect(issues("starttls") == [.fieldInvalid("tls")], "\(name): an unknown mode is refused")
        suite.expect(LuskoCloudSetupForm.validate(input(.ftp, ["host": "ftp.example.com"]), existingCount: 0).isEmpty,
                     "\(name): an empty choice is allowed and means off")
    }

    private static func testFTPHostUser(_ suite: TestSuite) {
        let name = "H7Forms.testFTPHostAndUserValidation"
        suite.expect(LuskoCloudSetupForm.validate(input(.ftp, ["host": "ftp.example.com", "user": "sam"]),
                                                  existingCount: 0).isEmpty, "\(name): a plain host and user pass")
        suite.expect(LuskoCloudSetupForm.validate(input(.ftp, ["host": "http://ftp.example.com"]),
                                                  existingCount: 0) == [.fieldInvalid("host")],
                     "\(name): a URL is not a host")
        suite.expect(LuskoCloudSetupForm.validate(input(.ftp, ["host": "ftp.example.com/path"]),
                                                  existingCount: 0) == [.fieldInvalid("host")],
                     "\(name): a path is not a host")
        suite.expect(LuskoCloudSetupForm.validate(input(.ftp, ["host": "ftp.example.com", "user": String(repeating: "u", count: 129)]),
                                                  existingCount: 0) == [.fieldInvalid("user")],
                     "\(name): a 129 character user is refused")
        suite.expect(LuskoCloudSetupForm.validate(input(.ftp, ["host": "ftp.example.com", "bogus": "x"]),
                                                  existingCount: 0) == [.fieldUnknown("bogus")],
                     "\(name): an unknown key is refused")
    }

    private static func testFTPTLSParameters(_ suite: TestSuite) {
        let name = "H7Forms.testFTPTLSMapsToRcloneOptions"
        func parameters(_ tls: String?) -> [String: LuskoJSONValue] {
            var fields = ["host": "ftp.example.com", "port": "2121", "user": "sam", "pass": "hunter2"]
            if let tls { fields["tls"] = tls }
            return LuskoCloudSetupForm.createParameters(for: input(.ftp, fields), client: LuskoCloudClient(source: .rcloneBuiltIn, clientID: nil, clientSecret: nil))
        }
        let implicit = parameters("implicit")
        suite.expect(implicit["tls"] == .string("true") && implicit["explicit_tls"] == nil,
                     "\(name): implicit sets tls only")
        let explicit = parameters("explicit")
        suite.expect(explicit["explicit_tls"] == .string("true") && explicit["tls"] == nil,
                     "\(name): explicit sets explicit_tls only")
        let off = parameters("off")
        suite.expect(off["tls"] == nil && off["explicit_tls"] == nil, "\(name): off sets neither")
        suite.expect(parameters(nil)["tls"] == nil, "\(name): an empty choice sets neither")
        suite.expect(implicit["port"] == .string("2121") && implicit["host"] == .string("ftp.example.com"),
                     "\(name): host and port are passed as text")
        suite.expect(implicit["pass"] == .string("hunter2"), "\(name): the password is passed once, for rc obscure")
    }

    private static func testB2Required(_ suite: TestSuite) {
        let name = "H7Forms.testB2RequiresBothSecrets"
        suite.expect(LuskoCloudSetupForm.validate(input(.b2, ["account": "abc123"]), existingCount: 0)
                        == [.fieldMissing("key")], "\(name): a missing key is refused")
        suite.expect(LuskoCloudSetupForm.validate(input(.b2, ["key": "K001secret"]), existingCount: 0)
                        == [.fieldMissing("account")], "\(name): a missing account is refused")
        suite.expect(LuskoCloudSetupForm.validate(input(.b2, ["account": "abc123", "key": "K001secret"]),
                                                  existingCount: 0).isEmpty, "\(name): both present passes")
        let secrets = LuskoCloudSetupForm.secretValues(of: input(.b2, ["account": "abc123", "key": "K001secret"]))
        suite.expect(Set(secrets) == ["abc123", "K001secret"], "\(name): both values are secrets for redaction")
    }

    private static func testFTPRequiresHost(_ suite: TestSuite) {
        let name = "H7Forms.testFTPRequiresHostNotPassword"
        suite.expect(LuskoCloudSetupForm.validate(input(.ftp, ["pass": "hunter2"]), existingCount: 0)
                        == [.fieldMissing("host")], "\(name): a password without a host is refused")
        suite.expect(LuskoCloudSetupForm.validate(input(.ftp, ["host": "ftp.example.com"]), existingCount: 0).isEmpty,
                     "\(name): anonymous FTP with no password passes")
    }
}
