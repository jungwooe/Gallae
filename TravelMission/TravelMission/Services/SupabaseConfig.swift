import Foundation

/// Supabase 프로젝트 연결 설정 로더.
/// 키는 절대 소스코드에 하드코딩하지 않으며, Xcode Scheme 환경변수 또는 로컬 xcconfig/Info.plist에서 주입합니다.
/// 키가 설정되지 않은 경우에만 앱은 로컬 Mock 폴백 모드로 동작합니다.
nonisolated struct SupabaseConfig: Sendable {
    let urlString: String
    let anonKey: String
    let sourceDescription: String

    init(
        urlString: String,
        anonKey: String,
        sourceDescription: String = "직접 주입"
    ) {
        self.urlString = Self.normalizeURLString(urlString)
        self.anonKey = Self.normalizeKeyString(anonKey)
        self.sourceDescription = sourceDescription
    }

    static func loadFromEnvironment(
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> SupabaseConfig {
        let envURL = normalizeURLString(environment["SUPABASE_URL"] ?? "")
        let envKey = normalizeKeyString(environment["SUPABASE_ANON_KEY"] ?? "")

        let plistURL = normalizeURLString((bundle.object(forInfoDictionaryKey: "SUPABASE_URL") as? String) ?? "")
        let plistKey = normalizeKeyString((bundle.object(forInfoDictionaryKey: "SUPABASE_ANON_KEY") as? String) ?? "")

        let hasEnvURL = !envURL.isEmpty
        let hasEnvKey = !envKey.isEmpty

        let resolvedURL = hasEnvURL ? envURL : plistURL
        let resolvedKey = hasEnvKey ? envKey : plistKey

        let source: String
        if hasEnvURL || hasEnvKey {
            source = "ProcessInfo.environment"
        } else if !plistURL.isEmpty || !plistKey.isEmpty {
            source = "Info.plist"
        } else {
            source = "미설정"
        }

        return SupabaseConfig(
            urlString: resolvedURL,
            anonKey: resolvedKey,
            sourceDescription: source
        )
    }

    /// 앞뒤 공백·줄바꿈·따옴표 및 끝 슬래시(`/`)를 모두 제거합니다.
    static func normalizeURLString(_ raw: String) -> String {
        var cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        return cleaned
    }

    /// 앞뒤 공백·줄바꿈·따옴표를 제거합니다.
    static func normalizeKeyString(_ raw: String) -> String {
        raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Legacy JWT 형식(`eyJ...`, 점 2개로 구분된 3파트)인지 여부.
    /// 새 Publishable 키(`sb_publishable_...`)는 JWT가 아니므로 `Authorization: Bearer` 헤더를 생략해야 PostgREST 401 오류를 방지할 수 있습니다.
    var isLegacyJWTKey: Bool {
        anonKey.split(separator: ".").count == 3
    }

    var keyTypeDescription: String {
        if anonKey.isEmpty { return "없음" }
        if anonKey.hasPrefix("sb_publishable_") { return "Publishable Key (sb_publishable)" }
        if isLegacyJWTKey { return "Legacy JWT Anon Key" }
        return "Custom/Unknown Key"
    }

    /// 디버그 로그용 키 앞 10자리 마스킹 문자열
    var maskedKeyPrefix: String {
        guard !anonKey.isEmpty else { return "(비어 있음)" }
        return "\(String(anonKey.prefix(10)))..."
    }

    var isConfigured: Bool {
        guard
            !urlString.isEmpty,
            !anonKey.isEmpty,
            !urlString.contains("your-project-id"),
            !anonKey.contains("your-supabase-anon-key"),
            !urlString.hasPrefix("$("),
            !anonKey.hasPrefix("$("),
            let url = URL(string: urlString),
            let scheme = url.scheme?.lowercased(),
            (scheme == "https" || scheme == "http"),
            url.host != nil
        else {
            return false
        }
        return true
    }

    var restBaseURL: URL? {
        guard isConfigured else { return nil }
        return URL(string: "\(urlString)/rest/v1")
    }

    var realtimeWebSocketURL: URL? {
        guard isConfigured, var components = URLComponents(string: urlString) else {
            return nil
        }
        components.scheme = components.scheme?.lowercased() == "http" ? "ws" : "wss"
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = "\(basePath)/realtime/v1/websocket"
        components.queryItems = [
            URLQueryItem(name: "apikey", value: anonKey),
            URLQueryItem(name: "vsn", value: "1.0.0")
        ]
        return components.url
    }

    var debugSummary: String {
        "source=\(sourceDescription), configured=\(isConfigured), url=\(urlString.isEmpty ? "(비어 있음)" : urlString), key=\(maskedKeyPrefix) [\(keyTypeDescription)]"
    }
}
