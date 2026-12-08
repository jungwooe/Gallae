import Foundation

// MARK: - Supabase 연동 모드 및 Realtime 연결 상태

nonisolated enum RoomConnectionMode: String, Codable, Hashable, Sendable {
    case supabaseLive
    case mockLocal

    var badgeTitle: String {
        switch self {
        case .supabaseLive: "실시간 동행 방"
        case .mockLocal: "체험용 동행 방"
        }
    }
}

nonisolated enum RealtimeConnectionState: Equatable, Sendable {
    case connecting
    case connected
    case reconnecting
    case mockLocal
    case disconnected

    var statusText: String {
        switch self {
        case .connecting: "실시간 연결 중..."
        case .connected: "실시간 동기화 중"
        case .reconnecting: "재연결 시도 중..."
        case .mockLocal: "체험 모드 진행 중"
        case .disconnected: "오프라인 상태"
        }
    }

    var isLive: Bool {
        self == .connected || self == .mockLocal
    }
}

// MARK: - rooms 테이블 매핑 모델

nonisolated struct TravelRoom: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let inviteCode: String
    let regionSlug: String
    let regionName: String
    let itinerary: RoutePlan
    let status: String
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case inviteCode = "invite_code"
        case regionSlug = "region_slug"
        case regionName = "region_name"
        case itinerary = "itinerary_json"
        case status
        case createdAt = "created_at"
    }

    /// iOS 커스텀 URL 스킴 (`gallae://join?code=XXXXXX`)
    var inviteURL: URL {
        URL(string: "gallae://join?code=\(inviteCode)")!
    }

    var inviteURLString: String {
        "gallae://join?code=\(inviteCode)"
    }

    /// 여행 중 스팟 교체 등으로 갱신된 동선(`RoutePlan`)을 반영한 사본을 반환합니다.
    func replacingItinerary(_ newItinerary: RoutePlan) -> TravelRoom {
        TravelRoom(
            id: id,
            inviteCode: inviteCode,
            regionSlug: regionSlug,
            regionName: regionName,
            itinerary: newItinerary,
            status: status,
            createdAt: createdAt
        )
    }

    /// 가독성 높은 6자리 초대 코드 생성 (혼동 문자 0/O/1/I 제외)
    static func generateInviteCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<6).compactMap { _ in alphabet.randomElement() })
    }

    /// 사용자 입력 문자열 정규화 (대문자 영숫자 6자리)
    static func sanitizeInviteCode(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics
        let filtered = raw
            .uppercased()
            .unicodeScalars
            .filter { allowed.contains($0) && $0.isASCII }
        return String(String.UnicodeScalarView(filtered).prefix(6))
    }

    /// `gallae://join?code=XXXXXX` (및 하위 호환 `travelmission://`) URL에서 6자리 초대 코드 추출
    static func extractInviteCode(from url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "gallae" || scheme == "travelmission" else {
            return nil
        }
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let code = components.queryItems?.first(where: { $0.name.lowercased() == "code" })?.value {
            let sanitized = sanitizeInviteCode(code)
            return sanitized.count == 6 ? sanitized : nil
        }
        let pathCode = sanitizeInviteCode(url.lastPathComponent)
        return pathCode.count == 6 ? pathCode : nil
    }

    /// QR 스캔 결과(URL 스킴 또는 순수 6자리 문자열)에서 초대 코드 파싱
    static func extractInviteCode(fromScannedPayload payload: String) -> String? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let code = extractInviteCode(from: url) {
            return code
        }
        let direct = sanitizeInviteCode(trimmed)
        return direct.count == 6 ? direct : nil
    }
}

// MARK: - room_members 테이블 매핑 모델

nonisolated struct RoomMember: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let roomId: UUID
    let nickname: String
    let isHost: Bool
    let joinedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case roomId = "room_id"
        case nickname
        case isHost = "is_host"
        case joinedAt = "joined_at"
    }

    var avatarInitial: String {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.first.map(String.init) ?? "?"
    }
}

// MARK: - room_missions 테이블 매핑 모델

nonisolated enum RoomMissionStatus: String, Codable, Hashable, Sendable {
    case pending
    case completed
    case skipped

    var badgeTitle: String {
        switch self {
        case .pending: "진행 대기"
        case .completed: "완료"
        case .skipped: "건너뜀"
        }
    }
}

nonisolated enum MissionSkipReason: String, CaseIterable, Identifiable, Sendable {
    case closedOrWaiting = "휴무/웨이팅"
    case scheduleChange = "일정 변경"
    case other = "기타"

    var id: String { rawValue }

    var title: String { rawValue }

    var subtitle: String {
        switch self {
        case .closedOrWaiting: "영업 휴무이거나 대기 줄이 길어 방문이 어려워요"
        case .scheduleChange: "컨디션이나 날씨에 맞춰 동선을 유연하게 바꿨어요"
        case .other: "다른 사유로 이번 장소는 건너뛰고 다음으로 이동해요"
        }
    }

    var iconName: String {
        switch self {
        case .closedOrWaiting: "clock.badge.exclamationmark"
        case .scheduleChange: "calendar.badge.clock"
        case .other: "ellipsis.circle"
        }
    }
}

nonisolated struct RoomMission: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let roomId: UUID
    let dayNumber: Int
    let stopOrder: Int
    let placeId: String
    let placeName: String
    let category: PlaceCategory
    let missionContent: String
    var status: RoomMissionStatus
    var isCompleted: Bool {
        didSet {
            if isCompleted {
                status = .completed
                skipReason = nil
                skippedBy = nil
                skippedAt = nil
            } else if status == .completed {
                status = .pending
            }
        }
    }
    var completedBy: String?
    var completedAt: Date?
    var skipReason: String?
    var skippedBy: String?
    var skippedAt: Date?

    init(
        id: UUID,
        roomId: UUID,
        dayNumber: Int,
        stopOrder: Int,
        placeId: String,
        placeName: String,
        category: PlaceCategory,
        missionContent: String,
        status: RoomMissionStatus? = nil,
        isCompleted: Bool = false,
        completedBy: String? = nil,
        completedAt: Date? = nil,
        skipReason: String? = nil,
        skippedBy: String? = nil,
        skippedAt: Date? = nil
    ) {
        self.id = id
        self.roomId = roomId
        self.dayNumber = dayNumber
        self.stopOrder = stopOrder
        self.placeId = placeId
        self.placeName = placeName
        self.category = category
        self.missionContent = missionContent

        let resolvedStatus = status ?? (isCompleted ? .completed : .pending)
        self.status = resolvedStatus
        self.isCompleted = (resolvedStatus == .completed)
        self.completedBy = resolvedStatus == .completed ? completedBy : nil
        self.completedAt = resolvedStatus == .completed ? completedAt : nil
        self.skipReason = resolvedStatus == .skipped ? skipReason : nil
        self.skippedBy = resolvedStatus == .skipped ? skippedBy : nil
        self.skippedAt = resolvedStatus == .skipped ? skippedAt : nil
    }

    enum CodingKeys: String, CodingKey {
        case id
        case roomId = "room_id"
        case dayNumber = "day_number"
        case stopOrder = "stop_order"
        case placeId = "place_id"
        case placeName = "place_name"
        case category
        case missionContent = "mission_content"
        case status
        case isCompleted = "is_completed"
        case completedBy = "completed_by"
        case completedAt = "completed_at"
        case skipReason = "skip_reason"
        case skippedBy = "skipped_by"
        case skippedAt = "skipped_at"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.roomId = try container.decode(UUID.self, forKey: .roomId)
        self.dayNumber = try container.decode(Int.self, forKey: .dayNumber)
        self.stopOrder = try container.decode(Int.self, forKey: .stopOrder)
        self.placeId = try container.decode(String.self, forKey: .placeId)
        self.placeName = try container.decode(String.self, forKey: .placeName)
        self.category = try container.decodeIfPresent(PlaceCategory.self, forKey: .category) ?? .attraction
        self.missionContent = try container.decode(String.self, forKey: .missionContent)

        let rawIsCompleted = try container.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
        let rawStatus = try container.decodeIfPresent(RoomMissionStatus.self, forKey: .status)
        let resolvedStatus: RoomMissionStatus = rawStatus ?? (rawIsCompleted ? .completed : .pending)

        self.status = resolvedStatus
        self.isCompleted = (resolvedStatus == .completed)
        self.completedBy = resolvedStatus == .completed
            ? try container.decodeIfPresent(String.self, forKey: .completedBy)
            : nil
        self.completedAt = resolvedStatus == .completed
            ? try container.decodeIfPresent(Date.self, forKey: .completedAt)
            : nil
        self.skipReason = resolvedStatus == .skipped
            ? try container.decodeIfPresent(String.self, forKey: .skipReason)
            : nil
        self.skippedBy = resolvedStatus == .skipped
            ? try container.decodeIfPresent(String.self, forKey: .skippedBy)
            : nil
        self.skippedAt = resolvedStatus == .skipped
            ? try container.decodeIfPresent(Date.self, forKey: .skippedAt)
            : nil
    }

    var isSkipped: Bool {
        status == .skipped
    }

    var isPending: Bool {
        status == .pending
    }

    var isResolved: Bool {
        status == .completed || status == .skipped
    }

    var formattedCompletedTime: String? {
        guard let completedAt else { return nil }
        return Self.timeFormatter.string(from: completedAt)
    }

    var formattedSkippedTime: String? {
        guard let skippedAt else { return nil }
        return Self.timeFormatter.string(from: skippedAt)
    }

    /// `skipped` 상태로 일관되게 전환한 사본을 반환합니다.
    func markedSkipped(reason: String?, skippedBy: String?, at date: Date = Date()) -> RoomMission {
        let cleanedReason = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedActor = skippedBy?.trimmingCharacters(in: .whitespacesAndNewlines)
        return RoomMission(
            id: id,
            roomId: roomId,
            dayNumber: dayNumber,
            stopOrder: stopOrder,
            placeId: placeId,
            placeName: placeName,
            category: category,
            missionContent: missionContent,
            status: .skipped,
            isCompleted: false,
            completedBy: nil,
            completedAt: nil,
            skipReason: (cleanedReason?.isEmpty == false) ? cleanedReason : nil,
            skippedBy: (cleanedActor?.isEmpty == false) ? cleanedActor : nil,
            skippedAt: date
        )
    }

    /// 진행 대기(`pending`) 상태의 미션 슬롯을 새 장소와 사진 미션으로 교체한 사본을 반환합니다.
    func replaced(with stop: RouteStopItem, missionContent: String? = nil) -> RoomMission {
        let resolvedContent: String
        if let missionContent, !missionContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedContent = missionContent.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            resolvedContent = MissionPromptCatalog.prompt(for: stop)
        }
        return RoomMission(
            id: id,
            roomId: roomId,
            dayNumber: dayNumber,
            stopOrder: stopOrder,
            placeId: stop.place.id,
            placeName: stop.place.name,
            category: stop.place.category,
            missionContent: resolvedContent,
            status: .pending,
            isCompleted: false,
            completedBy: nil,
            completedAt: nil,
            skipReason: nil,
            skippedBy: nil,
            skippedAt: nil
        )
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

// MARK: - 미션 진행률 및 여행 완료·리캡 진입 판정 계산기

nonisolated struct RoomMissionProgressSummary: Equatable, Sendable {
    let totalCount: Int
    let completedCount: Int
    let skippedCount: Int
    let pendingCount: Int

    var resolvedCount: Int {
        completedCount + skippedCount
    }

    var progressRatio: Double {
        guard totalCount > 0 else { return 0 }
        return min(1.0, Double(resolvedCount) / Double(totalCount))
    }

    var progressPercentage: Int {
        Int((progressRatio * 100).rounded())
    }

    /// 모든 미션이 `completed` 또는 `skipped` 처리되면(남은 `pending == 0`) 완료로 판정합니다.
    var isFullyResolved: Bool {
        totalCount > 0 && pendingCount == 0
    }

    var isTripCompleted: Bool {
        isFullyResolved
    }

    var canEnterRecap: Bool {
        isTripCompleted
    }

    static func evaluate(missions: [RoomMission]) -> RoomMissionProgressSummary {
        let total = missions.count
        let completed = missions.filter(\.isCompleted).count
        let skipped = missions.filter(\.isSkipped).count
        let pending = max(0, total - completed - skipped)
        return RoomMissionProgressSummary(
            totalCount: total,
            completedCount: completed,
            skippedCount: skipped,
            pendingCount: pending
        )
    }
}

// MARK: - 방 입장 / 생성 완료 세션 모델

nonisolated struct RoomSession: Identifiable, Hashable, Sendable {
    let room: TravelRoom
    let members: [RoomMember]
    let missions: [RoomMission]
    let currentMember: RoomMember
    let connectionMode: RoomConnectionMode
    let isHostProxyMode: Bool

    init(
        room: TravelRoom,
        members: [RoomMember],
        missions: [RoomMission],
        currentMember: RoomMember,
        connectionMode: RoomConnectionMode,
        isHostProxyMode: Bool = false
    ) {
        self.room = room
        self.members = members
        self.missions = missions
        self.currentMember = currentMember
        self.connectionMode = connectionMode
        self.isHostProxyMode = isHostProxyMode
    }

    var id: UUID { room.id }

    func withHostProxyMode(_ enabled: Bool) -> RoomSession {
        RoomSession(
            room: room,
            members: members,
            missions: missions,
            currentMember: currentMember,
            connectionMode: connectionMode,
            isHostProxyMode: enabled
        )
    }
}

// MARK: - Realtime 이벤트

nonisolated enum RoomRealtimeEvent: Sendable {
    case missionUpdated(RoomMission)
    case missionInserted(RoomMission)
    case memberJoined(RoomMember)
    case connectionStateChanged(RealtimeConnectionState)
}

// MARK: - 서울 5개 권역 시드 장소별 미션 생성기

nonisolated enum MissionPromptCatalog {
    private static let placeSpecificMissions: [String: String] = [
        // 서촌·부암동
        "seochon-daelim-museum": "전시 공간 앞 감각적인 파사드에서 동행자와 시선 교차 포즈로 인증샷 남기기",
        "seochon-tongin-market": "엽전 도시락에 서로가 추천하는 시장 반찬 1개씩 담고 첫 입 리액션 찍기",
        "seochon-suseongdong-valley": "기린교 위에서 인왕산 계곡 물소리가 들리는 5초 풍경 클립 기록하기",
        "buam-yundongju-museum": "시인의 언덕에서 서울 성곽 풍경을 바라보며 오늘 여행의 한 줄 시 남기기",
        "buam-seokpajeong-museum": "석파정 너럭바위 정원에서 가장 고즈넉한 각도를 찾아 베스트 컷 남기기",
        "seochon-staffpicks": "은행나무 중정 테라스에서 디저트와 함께 여유로운 테이블 플랫레이 찍기",
        "seochon-archivist": "아인슈페너 크림이 사라지기 전에 짠! 하고 건배 샷 남기기",
        "buam-sanmotungi-cafe": "북악산 파노라마 뷰 테라스에서 서울 전경을 배경으로 단체 점프/브이 샷 찍기",
        "seochon-tosokchon": "한옥 마당 앞에서 보양식 든든하게 채우고 가장 맛있었던 반찬 투표하기",
        "seochon-chebudong-janchijip": "들깨칼국수와 메밀전병이 나온 순간 김이 모락모락 나는 먹방 샷 찍기",
        "buam-jahasonmandu": "삼색 떡만두국 그릇 앞에서 오늘 코스 만족도 중간 점검하기",
        "buam-gyeyeolsa": "바삭한 후라이드 치킨과 통감자튀김으로 하루 완주 건배 인증하기",

        // 성수·서울숲
        "seongsu-seoul-forest": "거울연못 수면에 숲과 우리 모습이 함께 비치는 반영 사진 촬영하기",
        "seongsu-understands": "컨테이너 쇼룸 거리에서 서로에게 어울리는 소품 하나씩 추천해주기",
        "seongsu-yeonmujang-popup": "붉은 벽돌 팝업 스트리트에서 가장 마음에 든 브랜드 포토존 인증샷 찍기",
        "seongsu-camel-coffee": "서울숲 통창 뷰가 보이는 자리에서 핸드드립 커피 감상 한 줄 남기기",
        "seongsu-onion-cafe": "인더스트리얼 베이커리 옥상·중정에서 팡도르 슈가파우더 인증샷 찍기",
        "seongsu-halmae-recipe": "정갈한 가정식 한 상을 항공 샷으로 기록하고 원픽 반찬 고르기",
        "seongsu-somunnan-gamjatang": "깊은 감자탕 한 그릇 후 볶음밥 하트 모양 만들어 인증하기",
        "seongsu-ddarokukbap-bistro": "폭신한 오므라이스 커팅 순간을 짧은 슬로우 모션으로 남기기",

        // 연남·망원
        "yeonnam-forest-park": "경의선숲길 산책로에서 가장 개성 있는 소품샵·서점 앞 스냅 찍기",
        "yeonnam-dongjin-market": "공방 골목에서 여행 기념 미니 엽서나 키링 하나 구경하고 기록하기",
        "mangwon-traditional-market": "망원시장에서 간식 2가지 이상 사서 서로 한 입씩 나눠 먹기 인증",
        "yeonnam-layered-cafe": "유럽 빈티지 주택 인테리어 앞에서 베스트 디저트 픽 자랑하기",
        "mangwon-hangang-cafe": "한강 리버뷰 창가에서 노을빛과 함께 커피 잔 실루엣 샷 남기기",
        "yeonnam-sopoong-noodle": "바삭한 가지볶음 첫 입을 먹고 한 단어로 맛 평가하기",
        "mangwon-soondae-guk": "즉석 수타 우동과 왕돈까스 조합으로 로컬 노포 정복 인증하기",
        "mangwon-bistro-dinner": "망리단길 저녁 테이블에서 오늘 가장 기억에 남는 순간 공유하기",

        // 잠실·송리단길
        "jamsil-seokchon-lake": "석촌호수 수변 데크에서 타워 스카이라인이 한 프레임에 들어오게 촬영하기",
        "jamsil-museum-of-art": "전시·전망 감상 후 가장 인상 깊었던 장면을 서로에게 설명해주기",
        "jamsil-olympic-park": "초원 언덕길에서 하늘이 절반 이상 보이도록 감성 와이드 샷 찍기",
        "songridangil-knotted": "수제 파이와 따뜻한 음료를 두고 송리단길 티타임 인증하기",
        "jamsil-lounge-cafe": "미니멀 바에서 푸어오버 커피 향 맡고 오늘의 취향 원두 고르기",
        "songridangil-godit": "직화 파히타 플래터로 나만의 완벽한 타코 한 쌈 만들어 찍기",
        "songridangil-manpuku": "정갈한 덮밥 한 그릇 비우기 전 시그니처 비주얼 기록하기",
        "jamsil-hanwoo-bistro": "석촌호수 야경이 반짝이는 창가에서 여행 완주 건배 샷 남기기",

        // 익선동·을지로
        "ikseon-hanok-alley": "100년 한옥 골목 처마 아래서 뉴트로 감성 인물 사진 한 장 남기기",
        "ikseon-jongmyo-walk": "종묘 돌담길을 나란히 걸으며 발걸음 그림자 인증샷 찍기",
        "euljiro-sewoon-plaza": "다시세운 옥상전망대에서 남산과 도심 지붕을 배경으로 파노라마 샷 찍기",
        "ikseon-cheongsudang": "대나무 연못 정원 입구에서 스톤 드립 커피와 수플레 인증샷 남기기",
        "euljiro-horangii-coffee": "보행데크 감성과 함께 시그니처 라떼·후르츠 산도 한 컷 기록하기",
        "ikseon-changsudang-kitchen": "편백나무 찜 뚜껑을 여는 순간을 타이밍 맞춰 촬영하기",
        "euljiro-eulji-myeonok": "을지로 노포에서 첫 국물 한 모금 마시고 찐 미식 표정 남기기",
        "euljiro-manseon-hof": "힙지로 골목의 야장 분위기 속에서 오늘 하루 하이라이트 건배하기",

        // 신규 보강 스팟 미션
        "seochon-park-nosu-museum": "붉은 벽돌 근대 가옥 현관과 푸른 정원이 한 프레임에 담기게 인증샷 찍기",
        "seochon-boan1942-cafe": "보안1942 서가 앞에서 오늘 마음에 든 책 표지와 커피잔을 함께 담아 찍기",
        "seongsu-d-museum": "디뮤지엄 로비 전시 타이포그래피 앞에서 오늘의 전시 관람 인증샷 찍기",
        "seongsu-lcdc": "LCDC 중정 마당과 2층 계단이 함께 보이는 건축 감성 컷 찍기",
        "seongsu-lowkey-coffee": "따뜻한 우드 카운터 위 라떼 아트 또는 필터 커피 클로즈업 샷 찍기",
        "seongsu-nanpo": "정갈하게 말린 제철 회 묵은지말이 플레이트 인증샷 남기기",
        "yeonnam-books-alley": "독립서점 쇼윈도 앞에서 오늘의 기분과 닮은 책 제목 찾아 인증샷 찍기",
        "mangwon-seoul-battleship-park": "한강 수면 윤슬과 성산대교가 함께 들어오도록 와이드 풍경 샷 찍기",
        "yeonnam-taylor-coffee": "크림 모카 위 코코아 파우더가 온전할 때 완벽한 클로즈업 샷 찍기",
        "yeonnam-soyi-yeonnam": "진한 국물의 소고기 쌀국수와 고수·라임 토핑을 담아 이국적 먹방 샷 찍기",
        "songridangil-atelier-street": "송리단길 감성 쇼윈도나 예쁜 테라스 외관 앞에서 스트리트 인증샷 찍기",
        "jamsil-seokchon-west-lake": "호수 너머 매직캐슬이 배경에 선명하게 보이도록 동화 감성 인증샷 찍기",
        "songridangil-gabae-do": "부드러운 티라미수·판나코타 디저트와 커피잔을 차분한 조명 아래 담아 찍기",
        "songridangil-downtowner": "초록 아보카도가 듬뿍 들어간 수제버거 단면이 보이게 인증샷 찍기",
        "ikseon-nakwon-arcade": "낙원악기상가 복도에서 빈티지 기타·키보드 진열창 배경으로 뉴트로 샷 찍기",
        "euljiro-print-alley": "을지로 특유의 레트로 한글 간판과 좁은 계단 입구에서 필름 감성 스냅 찍기",
        "ikseon-mil-toast": "대나무 찜기 속 갓 나온 스팀 식빵을 결대로 찢기 직전 클로즈업 샷 찍기",
        "ikseon-changhwadang": "노릇노릇 구워진 모듬 지짐만두 한 접시와 쫄면 꿀조합 샷 찍기"
    ]

    static func prompt(for stop: RouteStopItem) -> String {
        if let serverRecommended = stop.recommendedMission?.trimmingCharacters(in: .whitespacesAndNewlines),
           !serverRecommended.isEmpty {
            return serverRecommended
        }
        if let firstFromPool = stop.place.missionPrompts?.first, !firstFromPool.isEmpty {
            return firstFromPool
        }
        if let specific = placeSpecificMissions[stop.place.id] {
            return specific
        }

        switch stop.place.category {
        case .attraction:
            return "\(stop.place.name)에서 \(stop.place.signature)을(를) 배경으로 동행자 인증샷 남기기"
        case .cafe:
            return "\(stop.place.name)에서 시그니처 음료와 디저트를 즐기며 여유로운 한 컷 기록하기"
        case .restaurant:
            return "\(stop.place.name)에서 대표 메뉴를 맛보고 오늘의 베스트 한 입을 공유하기"
        }
    }

    static func buildMissions(roomId: UUID, route: RoutePlan) -> [RoomMission] {
        var result: [RoomMission] = []
        for day in route.days {
            for stop in day.stops {
                result.append(
                    RoomMission(
                        id: UUID(),
                        roomId: roomId,
                        dayNumber: day.dayNumber,
                        stopOrder: stop.order,
                        placeId: stop.place.id,
                        placeName: stop.place.name,
                        category: stop.place.category,
                        missionContent: prompt(for: stop),
                        isCompleted: false,
                        completedBy: nil,
                        completedAt: nil
                    )
                )
            }
        }
        return result
    }
}
