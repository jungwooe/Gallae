import Foundation

// MARK: - 동행자 방 & 실시간 미션 서비스 프로토콜

protocol RoomServicing: Sendable {
    var isSupabaseConfigured: Bool { get }

    func createRoom(from route: RoutePlan, hostNickname: String) async throws -> RoomSession
    func joinRoom(inviteCode: String, nickname: String) async throws -> RoomSession
    func resumeRoom(record: ActiveRoomRecord, cachedSession: RoomSession?) async throws -> RoomSession
    func fetchMissions(roomId: UUID) async throws -> [RoomMission]
    func fetchMembers(roomId: UUID) async throws -> [RoomMember]
    func updateMissionCompletion(
        mission: RoomMission,
        isCompleted: Bool,
        completedBy: String?
    ) async throws -> RoomMission
    func skipMission(
        roomCode: String,
        mission: RoomMission,
        reason: String?,
        skippedBy: String?
    ) async throws -> RoomMission
    func swapMissionPlace(
        mission: RoomMission,
        replacementStop: RouteStopItem,
        updatedItinerary: RoutePlan
    ) async throws -> RoomMission

    func subscribe(roomId: UUID) -> AsyncStream<RoomRealtimeEvent>

    /// 로컬 Mock 모드에서 다른 동행자가 실시간으로 미션을 완료하는 이벤트를 즉시 테스트하기 위한 헬퍼
    func simulateCompanionCompletion(
        roomId: UUID,
        mission: RoomMission,
        companionNickname: String
    ) async -> RoomMission?
}

enum CompanionRoomError: LocalizedError, Sendable {
    case invalidInviteCode
    case roomNotFound(code: String)
    case emptyNickname
    case invalidRequest
    case networkUnavailable
    case timedOut
    case temporarySupabaseOutage
    case serverError(statusCode: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .invalidInviteCode:
            "6자리 영문·숫자 초대 코드를 정확히 입력해 주세요."
        case .roomNotFound(let code):
            "초대 코드 '\(code)'에 해당하는 여행 방을 찾지 못했어요."
        case .emptyNickname:
            "동행자 보드에 표시될 닉네임을 입력해 주세요."
        case .invalidRequest:
            "동행자 방에 연결할 수 없어요. 잠시 후 다시 시도해 주세요."
        case .networkUnavailable:
            "인터넷 연결이 불안정해 동행자 방과 통신하지 못했어요. 네트워크를 확인하고 다시 시도해 주세요."
        case .timedOut:
            "실시간 동기화 응답이 지연되고 있어요. 잠시 후 다시 시도해 주세요."
        case .temporarySupabaseOutage:
            "동행자 방 연결에 일시적인 오류가 발생했어요. 잠시 후 다시 시도해 주세요."
        case .serverError(let statusCode, let message):
            statusCode >= 500
                ? "동행자 방 연결이 잠시 지연되고 있어요. 잠시 후 다시 시도해 주세요."
                : AppErrorMapper.sanitizeUserFacingMessage(
                    message,
                    fallback: AppErrorMapper.defaultSyncFallbackMessage
                )
        }
    }
}

// MARK: - Supabase REST + Realtime WebSocket 통합 서비스 (미설정 시 Mock 자동 폴백)

final class CompanionRoomService: RoomServicing, @unchecked Sendable {
    static let shared = CompanionRoomService()

    private let config: SupabaseConfig
    private let apiBaseURLString: String
    private let session: URLSession
    private let mockStore: MockRoomStore

    var isSupabaseConfigured: Bool { config.isConfigured }

    init(
        config: SupabaseConfig = .loadFromEnvironment(),
        apiBaseURLString: String? = nil,
        session: URLSession = .shared,
        mockStore: MockRoomStore = .shared
    ) {
        self.config = config
        let envBase = ProcessInfo.processInfo.environment["API_BASE_URL"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBase = apiBaseURLString
            ?? (envBase?.isEmpty == false ? envBase : nil)
            ?? "http://127.0.0.1:8000"
        self.apiBaseURLString = resolvedBase.hasSuffix("/") ? String(resolvedBase.dropLast()) : resolvedBase
        self.session = session
        self.mockStore = mockStore
        print("[Supabase] 설정 초기화: \(config.debugSummary)")
    }

    func createRoom(from route: RoutePlan, hostNickname: String) async throws -> RoomSession {
        let cleanedNickname = hostNickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedNickname.isEmpty else {
            throw CompanionRoomError.emptyNickname
        }

        if config.isConfigured {
            print("[Supabase] 방 생성 시작 (\(config.debugSummary))")
            return try await createSupabaseRoom(from: route, hostNickname: cleanedNickname)
        }

        print("[Supabase] 환경 변수 미설정으로 Mock 모드 방 생성 (\(config.debugSummary))")
        return await mockStore.createRoom(from: route, hostNickname: cleanedNickname)
    }

    func joinRoom(inviteCode: String, nickname: String) async throws -> RoomSession {
        let sanitizedCode = TravelRoom.sanitizeInviteCode(inviteCode)
        guard sanitizedCode.count == 6 else {
            throw CompanionRoomError.invalidInviteCode
        }

        let cleanedNickname = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedNickname.isEmpty else {
            throw CompanionRoomError.emptyNickname
        }

        if config.isConfigured {
            print("[Supabase] 방 입장 시작 — code=\(sanitizedCode) (\(config.debugSummary))")
            return try await joinSupabaseRoom(inviteCode: sanitizedCode, nickname: cleanedNickname)
        }

        print("[Supabase] 환경 변수 미설정으로 Mock 모드 방 입장 — code=\(sanitizedCode)")
        return try await mockStore.joinRoom(inviteCode: sanitizedCode, nickname: cleanedNickname)
    }

    func resumeRoom(record: ActiveRoomRecord, cachedSession: RoomSession?) async throws -> RoomSession {
        if config.isConfigured {
            print("[Supabase] 활성 방 자동 복원 시작 — roomId=\(record.roomId), code=\(record.inviteCode)")
            return try await resumeSupabaseRoom(record: record)
        }

        print("[Supabase] Mock 모드 활성 방 자동 복원 — code=\(record.inviteCode)")
        return try await mockStore.resumeRoom(record: record, cachedSession: cachedSession)
    }

    func fetchMissions(roomId: UUID) async throws -> [RoomMission] {
        if config.isConfigured {
            return try await fetchSupabaseMissions(roomId: roomId)
        }
        return await mockStore.missions(for: roomId)
    }

    func fetchMembers(roomId: UUID) async throws -> [RoomMember] {
        if config.isConfigured {
            return try await fetchSupabaseMembers(roomId: roomId)
        }
        return await mockStore.members(for: roomId)
    }

    func updateMissionCompletion(
        mission: RoomMission,
        isCompleted: Bool,
        completedBy: String?
    ) async throws -> RoomMission {
        let now: Date? = isCompleted ? Date() : nil
        let actor: String? = isCompleted ? completedBy : nil

        if config.isConfigured {
            return try await patchSupabaseMission(
                missionId: mission.id,
                isCompleted: isCompleted,
                completedBy: actor,
                completedAt: now
            )
        }

        return await mockStore.updateMission(
            mission: mission,
            isCompleted: isCompleted,
            completedBy: actor,
            completedAt: now
        )
    }

    func skipMission(
        roomCode: String,
        mission: RoomMission,
        reason: String?,
        skippedBy: String?
    ) async throws -> RoomMission {
        let cleanedReason = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedReason = (cleanedReason?.isEmpty == false) ? cleanedReason : nil
        let cleanedActor = skippedBy?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedActor = (cleanedActor?.isEmpty == false) ? cleanedActor : nil

        if config.isConfigured {
            do {
                return try await postBackendSkipMission(
                    roomCode: roomCode,
                    missionId: mission.id,
                    reason: resolvedReason,
                    skippedBy: resolvedActor
                )
            } catch {
                // 백엔드 FastAPI 서버가 일시적으로 꺼져 있어도 Supabase Realtime 동기화가 끊기지 않도록 PostgREST로 폴백
                print("[RoomSkip] 백엔드 skip API 폴백 -> Supabase PostgREST 직접 PATCH: \(error.localizedDescription)")
                return try await patchSupabaseSkippedMission(
                    missionId: mission.id,
                    reason: resolvedReason,
                    skippedBy: resolvedActor,
                    skippedAt: Date()
                )
            }
        }

        return await mockStore.skipMission(
            mission: mission,
            reason: resolvedReason,
            skippedBy: resolvedActor,
            skippedAt: Date()
        )
    }

    func swapMissionPlace(
        mission: RoomMission,
        replacementStop: RouteStopItem,
        updatedItinerary: RoutePlan
    ) async throws -> RoomMission {
        let replacementMissionContent = MissionPromptCatalog.prompt(for: replacementStop)

        if config.isConfigured {
            let updatedMission = try await patchSupabaseSwappedMission(
                missionId: mission.id,
                replacementStop: replacementStop,
                missionContent: replacementMissionContent
            )
            // 동행자 복원 및 일정 동기화를 위해 rooms.itinerary_json도 함께 갱신 (실패해도 미션 교체는 유지)
            do {
                try await patchSupabaseRoomItinerary(roomId: mission.roomId, itinerary: updatedItinerary)
            } catch {
                #if DEBUG
                print("[Supabase][DEBUG] rooms.itinerary_json 보조 갱신 실패(무시): \(error)")
                #endif
            }
            return updatedMission
        }

        return await mockStore.swapMissionPlace(
            mission: mission,
            replacementStop: replacementStop,
            missionContent: replacementMissionContent,
            updatedItinerary: updatedItinerary
        )
    }

    func subscribe(roomId: UUID) -> AsyncStream<RoomRealtimeEvent> {
        if config.isConfigured, let wsURL = config.realtimeWebSocketURL {
            return SupabaseRealtimeStream.connect(
                webSocketURL: wsURL,
                roomId: roomId,
                session: session
            )
        }

        return AsyncStream { continuation in
            let task = Task {
                let id = await mockStore.addSubscriber(roomId: roomId, continuation: continuation)
                continuation.yield(.connectionStateChanged(.mockLocal))
                continuation.onTermination = { [mockStore] _ in
                    Task {
                        await mockStore.removeSubscriber(roomId: roomId, subscriberId: id)
                    }
                }
            }
            _ = task
        }
    }

    func simulateCompanionCompletion(
        roomId: UUID,
        mission: RoomMission,
        companionNickname: String
    ) async -> RoomMission? {
        if config.isConfigured {
            return try? await patchSupabaseMission(
                missionId: mission.id,
                isCompleted: true,
                completedBy: companionNickname,
                completedAt: Date()
            )
        }
        return await mockStore.simulateCompanionCompletion(
            roomId: roomId,
            mission: mission,
            companionNickname: companionNickname
        )
    }

    // MARK: - Supabase PostgREST Private Helpers

    private func makeSupabaseRequest(
        path: String,
        queryItems: [URLQueryItem] = [],
        method: String = "GET",
        prefer: String? = nil,
        body: Data? = nil
    ) throws -> URLRequest {
        guard let baseURL = config.restBaseURL else {
            throw CompanionRoomError.invalidRequest
        }
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !queryItems.isEmpty {
            components?.queryItems = queryItems
        }
        guard let url = components?.url else {
            throw CompanionRoomError.invalidRequest
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 10.0
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        // Legacy JWT Anon Key(`eyJ...`)는 Bearer 헤더와 함께 전송하고,
        // 새 Publishable Key(`sb_publishable_...`)는 JWT가 아니므로 Bearer 헤더를 보내면 PostgREST가 401 Invalid JWT를 반환합니다.
        if config.isLegacyJWTKey {
            request.setValue("Bearer \(config.anonKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let prefer {
            request.setValue(prefer, forHTTPHeaderField: "Prefer")
        }
        request.httpBody = body
        return request
    }

    private func perform<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        let method = request.httpMethod ?? "GET"
        let urlText = request.url?.absoluteString ?? "(invalid URL)"
        print("[Supabase] 요청: \(method) \(urlText) | key=\(config.maskedKeyPrefix) [\(config.keyTypeDescription)]")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError where urlError.code == .timedOut {
            print("[Supabase] 타임아웃 (\(method) \(urlText)): \(urlError.localizedDescription)")
            throw CompanionRoomError.timedOut
        } catch {
            print("[Supabase] 네트워크 오류 (\(method) \(urlText)): \(error.localizedDescription)")
            throw CompanionRoomError.networkUnavailable
        }

        guard let http = response as? HTTPURLResponse else {
            print("[Supabase] 응답 오류 (\(method) \(urlText)): HTTPURLResponse 변환 실패")
            throw CompanionRoomError.temporarySupabaseOutage
        }

        let bodyText = String(data: data, encoding: .utf8) ?? "(UTF-8 디코딩 불가, \(data.count) bytes)"
        print("[Supabase] 응답: HTTP \(http.statusCode) (\(method) \(urlText))")

        guard (200...299).contains(http.statusCode) else {
            print("[Supabase] 원본 에러 본문 (HTTP \(http.statusCode)): \(bodyText)")
            if http.statusCode >= 500 || http.statusCode == 429 {
                throw CompanionRoomError.temporarySupabaseOutage
            }
            throw CompanionRoomError.serverError(statusCode: http.statusCode, message: bodyText)
        }

        do {
            return try SupabaseJSONCodec.decoder.decode(type, from: data)
        } catch {
            print("[Supabase] JSON 디코딩 실패 (\(type)): \(error)")
            print("[Supabase] 원본 응답 본문: \(bodyText)")
            throw error
        }
    }

    private func createSupabaseRoom(from route: RoutePlan, hostNickname: String) async throws -> RoomSession {
        let roomId = UUID()
        let inviteCode = TravelRoom.generateInviteCode()

        let roomPayload = CreateRoomPayload(
            id: roomId,
            inviteCode: inviteCode,
            regionSlug: route.regionSlug,
            regionName: route.regionName,
            itinerary: route,
            status: "active"
        )
        let roomRequest = try makeSupabaseRequest(
            path: "rooms",
            method: "POST",
            prefer: "return=representation",
            body: try SupabaseJSONCodec.encoder.encode(roomPayload)
        )
        let createdRooms = try await perform(roomRequest, as: [TravelRoom].self)
        guard let room = createdRooms.first else {
            throw CompanionRoomError.serverError(statusCode: 500, message: "방 생성 결과가 비어 있습니다.")
        }

        let hostPayload = CreateMemberPayload(
            id: UUID(),
            roomId: room.id,
            nickname: hostNickname,
            isHost: true
        )
        let memberRequest = try makeSupabaseRequest(
            path: "room_members",
            method: "POST",
            prefer: "return=representation",
            body: try SupabaseJSONCodec.encoder.encode(hostPayload)
        )
        let members = try await perform(memberRequest, as: [RoomMember].self)
        guard let hostMember = members.first else {
            throw CompanionRoomError.serverError(statusCode: 500, message: "방장 등록 결과가 비어 있습니다.")
        }

        let seedMissions = MissionPromptCatalog.buildMissions(roomId: room.id, route: route)
        let missionPayloads = seedMissions.map(CreateMissionPayload.init(from:))
        let missionRequest = try makeSupabaseRequest(
            path: "room_missions",
            method: "POST",
            prefer: "return=representation",
            body: try SupabaseJSONCodec.encoder.encode(missionPayloads)
        )
        let insertedMissions = try await perform(missionRequest, as: [RoomMission].self)
            .sorted { ($0.dayNumber, $0.stopOrder) < ($1.dayNumber, $1.stopOrder) }

        return RoomSession(
            room: room,
            members: members,
            missions: insertedMissions,
            currentMember: hostMember,
            connectionMode: .supabaseLive
        )
    }

    private func joinSupabaseRoom(inviteCode: String, nickname: String) async throws -> RoomSession {
        let roomRequest = try makeSupabaseRequest(
            path: "rooms",
            queryItems: [
                URLQueryItem(name: "invite_code", value: "eq.\(inviteCode)"),
                URLQueryItem(name: "select", value: "*")
            ]
        )
        let rooms = try await perform(roomRequest, as: [TravelRoom].self)
        guard let room = rooms.first else {
            throw CompanionRoomError.roomNotFound(code: inviteCode)
        }

        let existingMembers = try await fetchSupabaseMembers(roomId: room.id)
        let joinedMember: RoomMember
        if let existing = existingMembers.first(where: { $0.nickname == nickname }) {
            joinedMember = existing
        } else {
            let memberPayload = CreateMemberPayload(
                id: UUID(),
                roomId: room.id,
                nickname: nickname,
                isHost: false
            )
            let joinRequest = try makeSupabaseRequest(
                path: "room_members",
                method: "POST",
                prefer: "return=representation",
                body: try SupabaseJSONCodec.encoder.encode(memberPayload)
            )
            let created = try await perform(joinRequest, as: [RoomMember].self)
            guard let first = created.first else {
                throw CompanionRoomError.serverError(statusCode: 500, message: "멤버 등록 실패")
            }
            joinedMember = first
        }

        async let membersTask = fetchSupabaseMembers(roomId: room.id)
        async let missionsTask = fetchSupabaseMissions(roomId: room.id)
        let (allMembers, missions) = try await (membersTask, missionsTask)

        return RoomSession(
            room: room,
            members: allMembers,
            missions: missions,
            currentMember: joinedMember,
            connectionMode: .supabaseLive
        )
    }

    private func resumeSupabaseRoom(record: ActiveRoomRecord) async throws -> RoomSession {
        let roomByIdRequest = try makeSupabaseRequest(
            path: "rooms",
            queryItems: [
                URLQueryItem(name: "id", value: "eq.\(record.roomId.uuidString.lowercased())"),
                URLQueryItem(name: "select", value: "*")
            ]
        )
        var rooms = try await perform(roomByIdRequest, as: [TravelRoom].self)
        if rooms.isEmpty {
            let roomByCodeRequest = try makeSupabaseRequest(
                path: "rooms",
                queryItems: [
                    URLQueryItem(name: "invite_code", value: "eq.\(record.inviteCode)"),
                    URLQueryItem(name: "select", value: "*")
                ]
            )
            rooms = try await perform(roomByCodeRequest, as: [TravelRoom].self)
        }

        guard let room = rooms.first else {
            throw CompanionRoomError.roomNotFound(code: record.inviteCode)
        }

        async let membersTask = fetchSupabaseMembers(roomId: room.id)
        async let missionsTask = fetchSupabaseMissions(roomId: room.id)
        let (allMembers, missions) = try await (membersTask, missionsTask)

        let resolvedMember: RoomMember
        if let matched = allMembers.first(where: { $0.nickname == record.nickname }) {
            resolvedMember = matched
        } else if let host = allMembers.first(where: \.isHost) {
            resolvedMember = host
        } else if let first = allMembers.first {
            resolvedMember = first
        } else {
            resolvedMember = RoomMember(
                id: UUID(),
                roomId: room.id,
                nickname: record.nickname.isEmpty ? "동행자" : record.nickname,
                isHost: record.isHost,
                joinedAt: Date()
            )
        }

        return RoomSession(
            room: room,
            members: allMembers,
            missions: missions,
            currentMember: resolvedMember,
            connectionMode: .supabaseLive,
            isHostProxyMode: record.isHostProxyMode
        )
    }

    private func fetchSupabaseMembers(roomId: UUID) async throws -> [RoomMember] {
        let request = try makeSupabaseRequest(
            path: "room_members",
            queryItems: [
                URLQueryItem(name: "room_id", value: "eq.\(roomId.uuidString.lowercased())"),
                URLQueryItem(name: "order", value: "joined_at.asc"),
                URLQueryItem(name: "select", value: "*")
            ]
        )
        return try await perform(request, as: [RoomMember].self)
    }

    private func fetchSupabaseMissions(roomId: UUID) async throws -> [RoomMission] {
        let request = try makeSupabaseRequest(
            path: "room_missions",
            queryItems: [
                URLQueryItem(name: "room_id", value: "eq.\(roomId.uuidString.lowercased())"),
                URLQueryItem(name: "order", value: "day_number.asc,stop_order.asc"),
                URLQueryItem(name: "select", value: "*")
            ]
        )
        return try await perform(request, as: [RoomMission].self)
    }

    private func postBackendSkipMission(
        roomCode: String,
        missionId: UUID,
        reason: String?,
        skippedBy: String?
    ) async throws -> RoomMission {
        let sanitizedCode = TravelRoom.sanitizeInviteCode(roomCode)
        guard sanitizedCode.count == 6 else {
            throw CompanionRoomError.invalidInviteCode
        }
        guard let url = URL(
            string: "\(apiBaseURLString)/api/rooms/\(sanitizedCode)/missions/\(missionId.uuidString.lowercased())/skip"
        ) else {
            throw CompanionRoomError.invalidRequest
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let bodyPayload = BackendSkipMissionRequest(reason: reason, skippedBy: skippedBy)
        request.httpBody = try SupabaseJSONCodec.encoder.encode(bodyPayload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError where urlError.code == .timedOut {
            throw CompanionRoomError.timedOut
        } catch {
            throw CompanionRoomError.networkUnavailable
        }

        guard let http = response as? HTTPURLResponse else {
            throw CompanionRoomError.temporarySupabaseOutage
        }
        guard (200...299).contains(http.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            if http.statusCode >= 500 || http.statusCode == 429 {
                throw CompanionRoomError.temporarySupabaseOutage
            }
            throw CompanionRoomError.serverError(statusCode: http.statusCode, message: bodyText)
        }

        let decoded = try SupabaseJSONCodec.decoder.decode(BackendMissionStatusResponse.self, from: data)
        return decoded.mission
    }

    private func patchSupabaseMission(
        missionId: UUID,
        isCompleted: Bool,
        completedBy: String?,
        completedAt: Date?
    ) async throws -> RoomMission {
        let payload = UpdateMissionPayload(
            status: isCompleted ? .completed : .pending,
            isCompleted: isCompleted,
            completedBy: completedBy,
            completedAt: completedAt
        )
        let request = try makeSupabaseRequest(
            path: "room_missions",
            queryItems: [
                URLQueryItem(name: "id", value: "eq.\(missionId.uuidString.lowercased())"),
                URLQueryItem(name: "select", value: "*")
            ],
            method: "PATCH",
            prefer: "return=representation",
            body: try SupabaseJSONCodec.encoder.encode(payload)
        )
        let updated = try await perform(request, as: [RoomMission].self)
        guard let first = updated.first else {
            throw CompanionRoomError.serverError(statusCode: 404, message: "대상 미션을 찾지 못했습니다.")
        }
        return first
    }

    private func patchSupabaseSkippedMission(
        missionId: UUID,
        reason: String?,
        skippedBy: String?,
        skippedAt: Date
    ) async throws -> RoomMission {
        let payload = SkipMissionPatchPayload(
            status: .skipped,
            isCompleted: false,
            skipReason: reason,
            skippedBy: skippedBy,
            skippedAt: skippedAt
        )
        let request = try makeSupabaseRequest(
            path: "room_missions",
            queryItems: [
                URLQueryItem(name: "id", value: "eq.\(missionId.uuidString.lowercased())"),
                URLQueryItem(name: "select", value: "*")
            ],
            method: "PATCH",
            prefer: "return=representation",
            body: try SupabaseJSONCodec.encoder.encode(payload)
        )
        let updated = try await perform(request, as: [RoomMission].self)
        guard let first = updated.first else {
            throw CompanionRoomError.serverError(statusCode: 404, message: "대상 미션을 찾지 못했습니다.")
        }
        return first
    }

    private func patchSupabaseSwappedMission(
        missionId: UUID,
        replacementStop: RouteStopItem,
        missionContent: String
    ) async throws -> RoomMission {
        let payload = SwapMissionPatchPayload(
            placeId: replacementStop.place.id,
            placeName: replacementStop.place.name,
            category: replacementStop.place.category,
            missionContent: missionContent
        )
        let request = try makeSupabaseRequest(
            path: "room_missions",
            queryItems: [
                URLQueryItem(name: "id", value: "eq.\(missionId.uuidString.lowercased())"),
                URLQueryItem(name: "select", value: "*")
            ],
            method: "PATCH",
            prefer: "return=representation",
            body: try SupabaseJSONCodec.encoder.encode(payload)
        )
        let updated = try await perform(request, as: [RoomMission].self)
        guard let first = updated.first else {
            throw CompanionRoomError.serverError(statusCode: 404, message: "교체할 미션을 찾지 못했습니다.")
        }
        return first
    }

    private func patchSupabaseRoomItinerary(
        roomId: UUID,
        itinerary: RoutePlan
    ) async throws {
        let payload = UpdateRoomItineraryPayload(itinerary: itinerary)
        let request = try makeSupabaseRequest(
            path: "rooms",
            queryItems: [
                URLQueryItem(name: "id", value: "eq.\(roomId.uuidString.lowercased())"),
                URLQueryItem(name: "select", value: "id")
            ],
            method: "PATCH",
            prefer: "return=minimal",
            body: try SupabaseJSONCodec.encoder.encode(payload)
        )
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CompanionRoomError.temporarySupabaseOutage
        }
    }
}

// MARK: - Supabase JSON Codec (PostgreSQL TIMESTAMPTZ 호환)

private nonisolated enum SupabaseJSONCodec {
    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = parseISO8601(string) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported ISO8601 date: \(string)"
            )
        }
        return decoder
    }

    private static func parseISO8601(_ value: String) -> Date? {
        // PostgreSQL TIMESTAMPTZ는 `+00` 단축 오프셋이나 6자리 마이크로초를 반환할 수 있음
        var normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasSuffix("+00") || normalized.hasSuffix("-00") {
            normalized += ":00"
        }

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: normalized) {
            return date
        }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let date = standard.date(from: normalized) {
            return date
        }

        let fallbackFormats = [
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ssXXXXX",
            "yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX",
            "yyyy-MM-dd HH:mm:ssXXXXX"
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in fallbackFormats {
            formatter.dateFormat = format
            if let date = formatter.date(from: normalized) {
                return date
            }
        }
        return nil
    }
}

// MARK: - Supabase REST Request Payloads

private nonisolated struct CreateRoomPayload: Encodable, Sendable {
    let id: UUID
    let inviteCode: String
    let regionSlug: String
    let regionName: String
    let itinerary: RoutePlan
    let status: String

    enum CodingKeys: String, CodingKey {
        case id
        case inviteCode = "invite_code"
        case regionSlug = "region_slug"
        case regionName = "region_name"
        case itinerary = "itinerary_json"
        case status
    }
}

private nonisolated struct CreateMemberPayload: Encodable, Sendable {
    let id: UUID
    let roomId: UUID
    let nickname: String
    let isHost: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case roomId = "room_id"
        case nickname
        case isHost = "is_host"
    }
}

private nonisolated struct CreateMissionPayload: Encodable, Sendable {
    let id: UUID
    let roomId: UUID
    let dayNumber: Int
    let stopOrder: Int
    let placeId: String
    let placeName: String
    let category: String
    let missionContent: String
    let isCompleted: Bool

    init(from mission: RoomMission) {
        self.id = mission.id
        self.roomId = mission.roomId
        self.dayNumber = mission.dayNumber
        self.stopOrder = mission.stopOrder
        self.placeId = mission.placeId
        self.placeName = mission.placeName
        self.category = mission.category.rawValue
        self.missionContent = mission.missionContent
        self.isCompleted = mission.isCompleted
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
        case isCompleted = "is_completed"
    }
}

private nonisolated struct BackendSkipMissionRequest: Encodable, Sendable {
    let reason: String?
    let skippedBy: String?

    enum CodingKeys: String, CodingKey {
        case reason
        case skippedBy = "skipped_by"
    }
}

private nonisolated struct BackendMissionStatusResponse: Decodable, Sendable {
    let roomCode: String
    let mission: RoomMission

    enum CodingKeys: String, CodingKey {
        case roomCode = "room_code"
        case mission
    }
}

private nonisolated struct UpdateMissionPayload: Encodable, Sendable {
    let status: RoomMissionStatus
    let isCompleted: Bool
    let completedBy: String?
    let completedAt: Date?

    enum CodingKeys: String, CodingKey {
        case status
        case isCompleted = "is_completed"
        case completedBy = "completed_by"
        case completedAt = "completed_at"
        case skipReason = "skip_reason"
        case skippedBy = "skipped_by"
        case skippedAt = "skipped_at"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(status.rawValue, forKey: .status)
        try container.encode(isCompleted, forKey: .isCompleted)
        if let completedBy {
            try container.encode(completedBy, forKey: .completedBy)
        } else {
            try container.encodeNil(forKey: .completedBy)
        }
        if let completedAt {
            try container.encode(completedAt, forKey: .completedAt)
        } else {
            try container.encodeNil(forKey: .completedAt)
        }
        try container.encodeNil(forKey: .skipReason)
        try container.encodeNil(forKey: .skippedBy)
        try container.encodeNil(forKey: .skippedAt)
    }
}

private nonisolated struct SkipMissionPatchPayload: Encodable, Sendable {
    let status: RoomMissionStatus
    let isCompleted: Bool
    let skipReason: String?
    let skippedBy: String?
    let skippedAt: Date

    enum CodingKeys: String, CodingKey {
        case status
        case isCompleted = "is_completed"
        case completedBy = "completed_by"
        case completedAt = "completed_at"
        case skipReason = "skip_reason"
        case skippedBy = "skipped_by"
        case skippedAt = "skipped_at"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(status.rawValue, forKey: .status)
        try container.encode(isCompleted, forKey: .isCompleted)
        try container.encodeNil(forKey: .completedBy)
        try container.encodeNil(forKey: .completedAt)
        if let skipReason {
            try container.encode(skipReason, forKey: .skipReason)
        } else {
            try container.encodeNil(forKey: .skipReason)
        }
        if let skippedBy {
            try container.encode(skippedBy, forKey: .skippedBy)
        } else {
            try container.encodeNil(forKey: .skippedBy)
        }
        try container.encode(skippedAt, forKey: .skippedAt)
    }
}

private nonisolated struct SwapMissionPatchPayload: Encodable, Sendable {
    let placeId: String
    let placeName: String
    let category: PlaceCategory
    let missionContent: String

    enum CodingKeys: String, CodingKey {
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

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(placeId, forKey: .placeId)
        try container.encode(placeName, forKey: .placeName)
        try container.encode(category.rawValue, forKey: .category)
        try container.encode(missionContent, forKey: .missionContent)
        try container.encode(RoomMissionStatus.pending.rawValue, forKey: .status)
        try container.encode(false, forKey: .isCompleted)
        try container.encodeNil(forKey: .completedBy)
        try container.encodeNil(forKey: .completedAt)
        try container.encodeNil(forKey: .skipReason)
        try container.encodeNil(forKey: .skippedBy)
        try container.encodeNil(forKey: .skippedAt)
    }
}

private nonisolated struct UpdateRoomItineraryPayload: Encodable, Sendable {
    let itinerary: RoutePlan

    enum CodingKeys: String, CodingKey {
        case itinerary = "itinerary_json"
    }
}

// MARK: - Supabase Realtime (Phoenix Channels v2 WebSocket) 클라이언트

private nonisolated enum SupabaseRealtimeStream {
    static func connect(
        webSocketURL: URL,
        roomId: UUID,
        session: URLSession
    ) -> AsyncStream<RoomRealtimeEvent> {
        AsyncStream { continuation in
            let runner = Task {
                let wsTask = session.webSocketTask(with: webSocketURL)
                wsTask.resume()
                continuation.yield(.connectionStateChanged(.connecting))

                let roomFilter = "room_id=eq.\(roomId.uuidString.lowercased())"
                let topic = "realtime:room-\(roomId.uuidString.lowercased())"

                let joinMessage: [String: Any] = [
                    "topic": topic,
                    "event": "phx_join",
                    "payload": [
                        "config": [
                            "broadcast": ["self": false],
                            "presence": ["key": ""],
                            "postgres_changes": [
                                [
                                    "event": "*",
                                    "schema": "public",
                                    "table": "room_missions",
                                    "filter": roomFilter
                                ],
                                [
                                    "event": "INSERT",
                                    "schema": "public",
                                    "table": "room_members",
                                    "filter": roomFilter
                                ]
                            ]
                        ]
                    ],
                    "ref": "1"
                ]

                if let joinData = try? JSONSerialization.data(withJSONObject: joinMessage),
                   let joinString = String(data: joinData, encoding: .utf8) {
                    print("[Supabase] Realtime 구독 요청: topic=\(topic)")
                    try? await wsTask.send(.string(joinString))
                }

                // 25초 주기 Phoenix Heartbeat
                let heartbeatTask = Task {
                    var refCounter = 10
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(25))
                        guard !Task.isCancelled else { break }
                        refCounter += 1
                        let hb: [String: Any] = [
                            "topic": "phoenix",
                            "event": "heartbeat",
                            "payload": [String: Any](),
                            "ref": "\(refCounter)"
                        ]
                        if let data = try? JSONSerialization.data(withJSONObject: hb),
                           let text = String(data: data, encoding: .utf8) {
                            try? await wsTask.send(.string(text))
                        }
                    }
                }

                defer {
                    heartbeatTask.cancel()
                    wsTask.cancel(with: .normalClosure, reason: nil)
                }

                while !Task.isCancelled {
                    do {
                        let message = try await wsTask.receive()
                        let rawData: Data?
                        switch message {
                        case .string(let text): rawData = text.data(using: .utf8)
                        case .data(let data): rawData = data
                        @unknown default: rawData = nil
                        }

                        if let rawData {
                            handleIncomingFrame(rawData, continuation: continuation)
                        }
                    } catch {
                        if !Task.isCancelled {
                            continuation.yield(.connectionStateChanged(.disconnected))
                        }
                        break
                    }
                }
            }

            continuation.onTermination = { _ in
                runner.cancel()
            }
        }
    }

    private static func handleIncomingFrame(
        _ data: Data,
        continuation: AsyncStream<RoomRealtimeEvent>.Continuation
    ) {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let event = json["event"] as? String
        else { return }

        if event == "phx_reply" {
            if let payload = json["payload"] as? [String: Any],
               let status = payload["status"] as? String,
               let topic = json["topic"] as? String,
               topic != "phoenix" {
                if status == "ok" {
                    print("[Supabase] Realtime 구독 완료: topic=\(topic)")
                    continuation.yield(.connectionStateChanged(.connected))
                } else {
                    print("[Supabase] Realtime 구독 오류: topic=\(topic), payload=\(payload)")
                }
            }
            return
        }

        guard event == "postgres_changes",
              let payload = json["payload"] as? [String: Any],
              let changeData = payload["data"] as? [String: Any],
              let table = changeData["table"] as? String,
              let record = changeData["record"] as? [String: Any],
              let recordData = try? JSONSerialization.data(withJSONObject: record)
        else { return }

        let changeType = (changeData["type"] as? String)?.uppercased() ?? "UPDATE"

        switch table {
        case "room_missions":
            if let mission = try? SupabaseJSONCodec.decoder.decode(RoomMission.self, from: recordData) {
                if changeType == "INSERT" {
                    continuation.yield(.missionInserted(mission))
                } else {
                    continuation.yield(.missionUpdated(mission))
                }
            }
        case "room_members":
            if let member = try? SupabaseJSONCodec.decoder.decode(RoomMember.self, from: recordData) {
                continuation.yield(.memberJoined(member))
            }
        default:
            break
        }
    }
}

// MARK: - 로컬 Mock 인메모리 저장소 (Supabase 키 미설정 시 실시간 UI 즉시 테스트)

actor MockRoomStore {
    static let shared = MockRoomStore()
    static let demoInviteCode = "SEOUL1"

    private struct StoredRoom {
        var room: TravelRoom
        var members: [RoomMember]
        var missions: [RoomMission]
    }

    private var roomsById: [UUID: StoredRoom] = [:]
    private var roomIdByInviteCode: [String: UUID] = [:]
    private var subscribers: [UUID: [UUID: AsyncStream<RoomRealtimeEvent>.Continuation]] = [:]
    private var didSeedDemoRoom = false

    private func ensureDemoRoomSeeded() async {
        guard !didSeedDemoRoom else { return }
        didSeedDemoRoom = true

        // 앱 최초 실행 시에도 '초대 코드로 방 입장하기'를 바로 체험할 수 있는 서울 데모 방 시드
        let demoRoute = await MainActor.run {
            LocalRouteFallbackPlanner.previewSampleRoute(
                transport: .publicTransit,
                duration: .oneNightTwoDays,
                partySize: .duo,
                relationship: .coupleDate
            )
        }
        let roomId = UUID(uuidString: "11111111-2222-3333-4444-555555555555") ?? UUID()
        let demoRoom = TravelRoom(
            id: roomId,
            inviteCode: Self.demoInviteCode,
            regionSlug: demoRoute.regionSlug,
            regionName: demoRoute.regionName,
            itinerary: demoRoute,
            status: "active",
            createdAt: Date().addingTimeInterval(-1800)
        )
        let host = RoomMember(
            id: UUID(),
            roomId: roomId,
            nickname: "지민",
            isHost: true,
            joinedAt: Date().addingTimeInterval(-1800)
        )
        let companion = RoomMember(
            id: UUID(),
            roomId: roomId,
            nickname: "민수",
            isHost: false,
            joinedAt: Date().addingTimeInterval(-1200)
        )
        var missions = MissionPromptCatalog.buildMissions(roomId: roomId, route: demoRoute)
        if !missions.isEmpty {
            missions[0].isCompleted = true
            missions[0].completedBy = "지민"
            missions[0].completedAt = Date().addingTimeInterval(-600)
        }

        roomsById[roomId] = StoredRoom(room: demoRoom, members: [host, companion], missions: missions)
        roomIdByInviteCode[Self.demoInviteCode] = roomId
    }

    func createRoom(from route: RoutePlan, hostNickname: String) async -> RoomSession {
        await ensureDemoRoomSeeded()
        var code = TravelRoom.generateInviteCode()
        while roomIdByInviteCode[code] != nil {
            code = TravelRoom.generateInviteCode()
        }

        let roomId = UUID()
        let room = TravelRoom(
            id: roomId,
            inviteCode: code,
            regionSlug: route.regionSlug,
            regionName: route.regionName,
            itinerary: route,
            status: "active",
            createdAt: Date()
        )
        let host = RoomMember(
            id: UUID(),
            roomId: roomId,
            nickname: hostNickname,
            isHost: true,
            joinedAt: Date()
        )
        let missions = MissionPromptCatalog.buildMissions(roomId: roomId, route: route)

        roomsById[roomId] = StoredRoom(room: room, members: [host], missions: missions)
        roomIdByInviteCode[code] = roomId

        return RoomSession(
            room: room,
            members: [host],
            missions: missions,
            currentMember: host,
            connectionMode: .mockLocal
        )
    }

    func joinRoom(inviteCode: String, nickname: String) async throws -> RoomSession {
        await ensureDemoRoomSeeded()
        let code = TravelRoom.sanitizeInviteCode(inviteCode)
        guard let roomId = roomIdByInviteCode[code], var stored = roomsById[roomId] else {
            throw CompanionRoomError.roomNotFound(code: code)
        }

        let member: RoomMember
        if let existing = stored.members.first(where: { $0.nickname == nickname }) {
            member = existing
        } else {
            let newMember = RoomMember(
                id: UUID(),
                roomId: roomId,
                nickname: nickname,
                isHost: false,
                joinedAt: Date()
            )
            stored.members.append(newMember)
            roomsById[roomId] = stored
            member = newMember
            broadcast(roomId: roomId, event: .memberJoined(newMember))
        }

        return RoomSession(
            room: stored.room,
            members: stored.members,
            missions: stored.missions,
            currentMember: member,
            connectionMode: .mockLocal
        )
    }

    func resumeRoom(record: ActiveRoomRecord, cachedSession: RoomSession?) async throws -> RoomSession {
        await ensureDemoRoomSeeded()

        if let stored = roomsById[record.roomId] {
            let member = stored.members.first(where: { $0.nickname == record.nickname })
                ?? stored.members.first(where: \.isHost)
                ?? stored.members.first
                ?? RoomMember(id: UUID(), roomId: stored.room.id, nickname: record.nickname, isHost: record.isHost, joinedAt: Date())
            return RoomSession(
                room: stored.room,
                members: stored.members,
                missions: stored.missions,
                currentMember: member,
                connectionMode: .mockLocal,
                isHostProxyMode: record.isHostProxyMode
            )
        }

        if let cachedSession {
            let restored = StoredRoom(
                room: cachedSession.room,
                members: cachedSession.members,
                missions: cachedSession.missions
            )
            roomsById[cachedSession.room.id] = restored
            roomIdByInviteCode[cachedSession.room.inviteCode] = cachedSession.room.id
            return cachedSession.withHostProxyMode(cachedSession.isHostProxyMode || record.isHostProxyMode)
        }

        if let existingId = roomIdByInviteCode[record.inviteCode], let stored = roomsById[existingId] {
            let member = stored.members.first(where: { $0.nickname == record.nickname })
                ?? stored.members.first(where: \.isHost)
                ?? stored.members.first
                ?? RoomMember(id: UUID(), roomId: stored.room.id, nickname: record.nickname, isHost: record.isHost, joinedAt: Date())
            return RoomSession(
                room: stored.room,
                members: stored.members,
                missions: stored.missions,
                currentMember: member,
                connectionMode: .mockLocal,
                isHostProxyMode: record.isHostProxyMode
            )
        }

        throw CompanionRoomError.roomNotFound(code: record.inviteCode)
    }

    func missions(for roomId: UUID) -> [RoomMission] {
        roomsById[roomId]?.missions ?? []
    }

    func members(for roomId: UUID) -> [RoomMember] {
        roomsById[roomId]?.members ?? []
    }

    func updateMission(
        mission: RoomMission,
        isCompleted: Bool,
        completedBy: String?,
        completedAt: Date?
    ) -> RoomMission {
        var updated = mission
        updated.status = isCompleted ? .completed : .pending
        updated.isCompleted = isCompleted
        updated.completedBy = isCompleted ? completedBy : nil
        updated.completedAt = isCompleted ? completedAt : nil
        updated.skipReason = nil
        updated.skippedBy = nil
        updated.skippedAt = nil

        if var stored = roomsById[mission.roomId],
           let idx = stored.missions.firstIndex(where: { $0.id == mission.id }) {
            stored.missions[idx] = updated
            roomsById[mission.roomId] = stored
        }

        broadcast(roomId: mission.roomId, event: .missionUpdated(updated))
        return updated
    }

    func skipMission(
        mission: RoomMission,
        reason: String?,
        skippedBy: String?,
        skippedAt: Date
    ) -> RoomMission {
        let updated = mission.markedSkipped(reason: reason, skippedBy: skippedBy, at: skippedAt)

        if var stored = roomsById[mission.roomId],
           let idx = stored.missions.firstIndex(where: { $0.id == mission.id }) {
            stored.missions[idx] = updated
            roomsById[mission.roomId] = stored
        }

        broadcast(roomId: mission.roomId, event: .missionUpdated(updated))
        return updated
    }

    func swapMissionPlace(
        mission: RoomMission,
        replacementStop: RouteStopItem,
        missionContent: String,
        updatedItinerary: RoutePlan
    ) -> RoomMission {
        let updated = mission.replaced(with: replacementStop, missionContent: missionContent)

        if var stored = roomsById[mission.roomId] {
            stored.room = stored.room.replacingItinerary(updatedItinerary)
            if let idx = stored.missions.firstIndex(where: { $0.id == mission.id }) {
                stored.missions[idx] = updated
            }
            roomsById[mission.roomId] = stored
        }

        broadcast(roomId: mission.roomId, event: .missionUpdated(updated))
        return updated
    }

    func simulateCompanionCompletion(
        roomId: UUID,
        mission: RoomMission,
        companionNickname: String
    ) -> RoomMission? {
        if var stored = roomsById[roomId] {
            if !stored.members.contains(where: { $0.nickname == companionNickname }) {
                let virtualCompanion = RoomMember(
                    id: UUID(),
                    roomId: roomId,
                    nickname: companionNickname,
                    isHost: false,
                    joinedAt: Date()
                )
                stored.members.append(virtualCompanion)
                roomsById[roomId] = stored
                broadcast(roomId: roomId, event: .memberJoined(virtualCompanion))
            }
        }

        return updateMission(
            mission: mission,
            isCompleted: true,
            completedBy: companionNickname,
            completedAt: Date()
        )
    }

    func addSubscriber(
        roomId: UUID,
        continuation: AsyncStream<RoomRealtimeEvent>.Continuation
    ) -> UUID {
        let id = UUID()
        subscribers[roomId, default: [:]][id] = continuation
        return id
    }

    func removeSubscriber(roomId: UUID, subscriberId: UUID) {
        subscribers[roomId]?[subscriberId] = nil
    }

    private func broadcast(roomId: UUID, event: RoomRealtimeEvent) {
        guard let roomSubscribers = subscribers[roomId] else { return }
        for continuation in roomSubscribers.values {
            continuation.yield(event)
        }
    }
}

// MARK: - Xcode Preview 전용 Mock 서비스

struct PreviewRoomService: RoomServicing {
    var isSupabaseConfigured: Bool { false }

    func createRoom(from route: RoutePlan, hostNickname: String) async throws -> RoomSession {
        await MockRoomStore.shared.createRoom(from: route, hostNickname: hostNickname)
    }

    func joinRoom(inviteCode: String, nickname: String) async throws -> RoomSession {
        try await MockRoomStore.shared.joinRoom(inviteCode: inviteCode, nickname: nickname)
    }

    func resumeRoom(record: ActiveRoomRecord, cachedSession: RoomSession?) async throws -> RoomSession {
        if let cachedSession { return cachedSession }
        return try await MockRoomStore.shared.resumeRoom(record: record, cachedSession: nil)
    }

    func fetchMissions(roomId: UUID) async throws -> [RoomMission] {
        await MockRoomStore.shared.missions(for: roomId)
    }

    func fetchMembers(roomId: UUID) async throws -> [RoomMember] {
        await MockRoomStore.shared.members(for: roomId)
    }

    func updateMissionCompletion(
        mission: RoomMission,
        isCompleted: Bool,
        completedBy: String?
    ) async throws -> RoomMission {
        await MockRoomStore.shared.updateMission(
            mission: mission,
            isCompleted: isCompleted,
            completedBy: isCompleted ? completedBy : nil,
            completedAt: isCompleted ? Date() : nil
        )
    }

    func skipMission(
        roomCode: String,
        mission: RoomMission,
        reason: String?,
        skippedBy: String?
    ) async throws -> RoomMission {
        await MockRoomStore.shared.skipMission(
            mission: mission,
            reason: reason,
            skippedBy: skippedBy,
            skippedAt: Date()
        )
    }

    func swapMissionPlace(
        mission: RoomMission,
        replacementStop: RouteStopItem,
        updatedItinerary: RoutePlan
    ) async throws -> RoomMission {
        let content = MissionPromptCatalog.prompt(for: replacementStop)
        return await MockRoomStore.shared.swapMissionPlace(
            mission: mission,
            replacementStop: replacementStop,
            missionContent: content,
            updatedItinerary: updatedItinerary
        )
    }

    func subscribe(roomId: UUID) -> AsyncStream<RoomRealtimeEvent> {
        AsyncStream { continuation in
            continuation.yield(.connectionStateChanged(.mockLocal))
        }
    }

    func simulateCompanionCompletion(
        roomId: UUID,
        mission: RoomMission,
        companionNickname: String
    ) async -> RoomMission? {
        await MockRoomStore.shared.simulateCompanionCompletion(
            roomId: roomId,
            mission: mission,
            companionNickname: companionNickname
        )
    }

    static func sampleSession(isHostProxyMode: Bool = false) -> RoomSession {
        let route = LocalRouteFallbackPlanner.previewSampleRoute(
            transport: .publicTransit,
            duration: .oneNightTwoDays,
            partySize: .duo,
            relationship: .coupleDate
        )
        let roomId = UUID()
        let room = TravelRoom(
            id: roomId,
            inviteCode: "SEOUL1",
            regionSlug: route.regionSlug,
            regionName: route.regionName,
            itinerary: route,
            status: "active",
            createdAt: Date()
        )
        let me = RoomMember(id: UUID(), roomId: roomId, nickname: "정우", isHost: true, joinedAt: Date())
        let friend = RoomMember(id: UUID(), roomId: roomId, nickname: "지민", isHost: false, joinedAt: Date())
        var missions = MissionPromptCatalog.buildMissions(roomId: roomId, route: route)
        if !missions.isEmpty {
            missions[0].isCompleted = true
            missions[0].completedBy = isHostProxyMode ? "정우" : "지민"
            missions[0].completedAt = Date().addingTimeInterval(-300)
        }
        return RoomSession(
            room: room,
            members: isHostProxyMode ? [me] : [me, friend],
            missions: missions,
            currentMember: me,
            connectionMode: .mockLocal,
            isHostProxyMode: isHostProxyMode
        )
    }
}
