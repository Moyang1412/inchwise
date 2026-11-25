import Foundation

extension IntegrationSelfTests {
    static func m3QuotaAndDiagnosticsChecks(directory: URL) async throws {
        let fixtureKey = "not-a-real-key"
        let monthName = String(FollowerAPI.day().prefix(7)) + ".json"

        // 1. Registered get_user_info path
        guard FollowerAPI.knownPaths.contains("/api/v1/tikhub/user/get_user_info") else {
            throw NSError(domain: "IntegrationSelfTests", code: 301, userInfo: [NSLocalizedDescriptionKey: "Missing tikhub/user/get_user_info in FollowerAPI.knownPaths"])
        }

        // 2. Boundary: missing budget dir & file -> (0, 5_000) AND creates zero files/dirs
        let missingSupport = directory.appendingPathComponent("missing-support", isDirectory: true)
        let missingUsage = try FollowerAPI.monthlyUsage(support: missingSupport)
        guard missingUsage == (0, FollowerAPI.monthlyRequestLimit),
              !FileManager.default.fileExists(atPath: missingSupport.path) else {
            throw NSError(domain: "IntegrationSelfTests", code: 302, userInfo: [NSLocalizedDescriptionKey: "monthlyUsage must return (0, 5000) without creating directories"])
        }

        // 3. Boundary: 4999 -> 5000 -> blocked
        let boundarySupport = directory.appendingPathComponent("boundary-support", isDirectory: true)
        let boundaryBudget = boundarySupport.appendingPathComponent("Inchwise/budget", isDirectory: true)
        try FileManager.default.createDirectory(at: boundaryBudget, withIntermediateDirectories: true)
        let boundaryMonth = boundaryBudget.appendingPathComponent(monthName)
        try JSONEncoder().encode(4_999).write(to: boundaryMonth)
        guard try FollowerAPI.monthlyUsage(support: boundarySupport) == (4_999, 5_000) else {
            throw NSError(domain: "IntegrationSelfTests", code: 303, userInfo: [NSLocalizedDescriptionKey: "Expected 4999 usage"])
        }
        try FollowerAPI.reserve(path: "/api/v1/tikhub/user/get_user_info", root: boundaryBudget)
        guard try FollowerAPI.monthlyUsage(support: boundarySupport) == (5_000, 5_000) else {
            throw NSError(domain: "IntegrationSelfTests", code: 304, userInfo: [NSLocalizedDescriptionKey: "Expected 5000 usage after reserve"])
        }

        // 4. Boundary: 5001 -> monthlyUsage returns (5001, 5000), reserve throws without overwriting 5001
        try JSONEncoder().encode(5_001).write(to: boundaryMonth)
        guard try FollowerAPI.monthlyUsage(support: boundarySupport) == (5_001, 5_000) else {
            throw NSError(domain: "IntegrationSelfTests", code: 305, userInfo: [NSLocalizedDescriptionKey: "Expected 5001 usage"])
        }
        do {
            try FollowerAPI.reserve(path: "/api/v1/tikhub/user/get_user_info", root: boundaryBudget)
            throw NSError(domain: "IntegrationSelfTests", code: 306, userInfo: [NSLocalizedDescriptionKey: "5001 must fail reserve"])
        } catch IntegrationError.followerBudgetExhausted {
            guard try FollowerAPI.monthlyUsage(support: boundarySupport) == (5_001, 5_000) else {
                throw NSError(domain: "IntegrationSelfTests", code: 307, userInfo: [NSLocalizedDescriptionKey: "Rejected reserve must not mutate 5001"])
            }
        }

        // 5. Boundary: corrupt JSON & negative counts fail closed without overwriting file
        for badPayload in ["{broken", "\"bad\"", "-1"] {
            try Data(badPayload.utf8).write(to: boundaryMonth)
            do {
                _ = try FollowerAPI.monthlyUsage(support: boundarySupport)
                throw NSError(domain: "IntegrationSelfTests", code: 308, userInfo: [NSLocalizedDescriptionKey: "monthlyUsage must fail closed for \(badPayload)"])
            } catch {}
            do {
                try FollowerAPI.reserve(path: "/api/v1/tikhub/user/get_user_info", root: boundaryBudget)
                throw NSError(domain: "IntegrationSelfTests", code: 309, userInfo: [NSLocalizedDescriptionKey: "reserve must fail closed for \(badPayload)"])
            } catch {}
            let unchanged = try String(contentsOf: boundaryMonth, encoding: .utf8)
            guard unchanged == badPayload else {
                throw NSError(domain: "IntegrationSelfTests", code: 310, userInfo: [NSLocalizedDescriptionKey: "Corrupt/negative file was overwritten"])
            }
        }

        // 6. Boundary: DataLocations.budget conflict fails closed
        let conflictSupport = directory.appendingPathComponent("conflict-support", isDirectory: true)
        try FileManager.default.createDirectory(at: conflictSupport.appendingPathComponent("CutLoomBudget"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: conflictSupport.appendingPathComponent("Inchwise/budget"), withIntermediateDirectories: true)
        do {
            _ = try FollowerAPI.monthlyUsage(support: conflictSupport)
            throw NSError(domain: "IntegrationSelfTests", code: 311, userInfo: [NSLocalizedDescriptionKey: "Budget conflict must fail closed"])
        } catch {}

        // 7. TikHub testTikHubConnection (200, disabled, 401)
        let diag = try await FollowerAPI.testTikHubConnection(key: fixtureKey) { req in
            guard req.url?.path == "/api/v1/tikhub/user/get_user_info", req.httpMethod == "GET" else {
                throw NSError(domain: "IntegrationSelfTests", code: 312, userInfo: [NSLocalizedDescriptionKey: "Unexpected TikHub diagnostic request"])
            }
            let json = #"{"code":200,"api_key_data":{"api_key_name":"Main"},"user_data":{"balance":25.4,"free_credit":1.0,"account_disabled":false}}"#
            return (Data(json.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        guard diag.balance == 25.4, diag.keyName == "Main", diag.summary.contains("$25.40") else {
            throw NSError(domain: "IntegrationSelfTests", code: 313, userInfo: [NSLocalizedDescriptionKey: "Unexpected TikHubDiagnostics: \(diag)"])
        }
        do {
            _ = try await FollowerAPI.testTikHubConnection(key: fixtureKey) { req in
                let json = #"{"code":200,"user_data":{"account_disabled":true}}"#
                return (Data(json.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            throw NSError(domain: "IntegrationSelfTests", code: 314, userInfo: [NSLocalizedDescriptionKey: "Disabled account should fail"])
        } catch {}
        do {
            _ = try await FollowerAPI.testTikHubConnection(key: fixtureKey) { req in
                (Data(fixtureKey.utf8), HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!)
            }
            throw NSError(domain: "IntegrationSelfTests", code: 315, userInfo: [NSLocalizedDescriptionKey: "401 should fail"])
        } catch let err as IntegrationError {
            guard !err.localizedDescription.contains(fixtureKey) else {
                throw NSError(domain: "IntegrationSelfTests", code: 316, userInfo: [NSLocalizedDescriptionKey: "Key leaked"])
            }
        }
        for sneakyTikHub in [
            #"{"code":"401","message":"Invalid API Key"}"#,
            #"{"detail":"Not authenticated"}"#,
            #"{"code":200,"data":{}}"#,
        ] {
            do {
                _ = try await FollowerAPI.testTikHubConnection(key: fixtureKey) { req in
                    (Data(sneakyTikHub.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                throw NSError(domain: "IntegrationSelfTests", code: 321, userInfo: [NSLocalizedDescriptionKey: "TikHub HTTP 200 error payload must fail: \(sneakyTikHub)"])
            } catch let err as IntegrationError {
                guard !err.localizedDescription.contains(fixtureKey) else {
                    throw NSError(domain: "IntegrationSelfTests", code: 322, userInfo: [NSLocalizedDescriptionKey: "TikHub key leaked"])
                }
            }
        }

        // 8. DeepSeek testConnection (200 & 401 & sneaky HTTP 200 error payloads)
        let dsStatus = try await DeepSeekClient(key: fixtureKey) { req in
            guard req.url?.path == "/models", req.httpMethod == "GET" else {
                throw NSError(domain: "IntegrationSelfTests", code: 317, userInfo: [NSLocalizedDescriptionKey: "Unexpected DeepSeek models request"])
            }
            let json = #"{"object":"list","data":[{"id":"deepseek-chat"}]}"#
            return (Data(json.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }.testConnection()
        guard dsStatus.contains("1 个") else {
            throw NSError(domain: "IntegrationSelfTests", code: 318, userInfo: [NSLocalizedDescriptionKey: "Unexpected DeepSeek testConnection: \(dsStatus)"])
        }
        do {
            _ = try await DeepSeekClient(key: fixtureKey) { req in
                (Data(fixtureKey.utf8), HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!)
            }.testConnection()
            throw NSError(domain: "IntegrationSelfTests", code: 319, userInfo: [NSLocalizedDescriptionKey: "DeepSeek 401 should fail"])
        } catch let err as IntegrationError {
            guard !err.localizedDescription.contains(fixtureKey) else {
                throw NSError(domain: "IntegrationSelfTests", code: 320, userInfo: [NSLocalizedDescriptionKey: "DeepSeek key leaked"])
            }
        }
        for sneakyDeepSeek in [
            #"{"error":"unauthorized"}"#,
            #"{"message":"proxy error"}"#,
            #"{"error":{"message":"bad key"},"data":[{"id":"deepseek-chat"}]}"#,
        ] {
            do {
                _ = try await DeepSeekClient(key: fixtureKey) { req in
                    (Data(sneakyDeepSeek.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }.testConnection()
                throw NSError(domain: "IntegrationSelfTests", code: 323, userInfo: [NSLocalizedDescriptionKey: "DeepSeek HTTP 200 error payload must fail: \(sneakyDeepSeek)"])
            } catch let err as IntegrationError {
                guard !err.localizedDescription.contains(fixtureKey) else {
                    throw NSError(domain: "IntegrationSelfTests", code: 324, userInfo: [NSLocalizedDescriptionKey: "DeepSeek key leaked"])
                }
            }
        }
    }
}
