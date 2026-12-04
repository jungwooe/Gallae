-- ============================================================================
-- TravelMission: 동행자 방(rooms), 멤버(room_members), 실시간 미션(room_missions)
-- Supabase PostgreSQL Schema + Realtime + Row Level Security (RLS)
-- ============================================================================
-- 실행 방법:
--   Supabase Dashboard > SQL Editor 에서 이 파일 전체를 복사해 실행하세요.
--   반복 실행해도 안전하도록 IF NOT EXISTS / DROP POLICY IF EXISTS 구문을 사용합니다.
-- ============================================================================

-- UUID 생성 확장 (Supabase 기본 활성화되어 있으나 명시적으로 보장)
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ============================================================================
-- 1. rooms: 동행자 여행 방 테이블
--    - 방 ID, 6자리 초대 코드, 선택된 서울 파일럿 권역, 일차별 동선 JSON, 생성일
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.rooms (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    invite_code CHAR(6) NOT NULL UNIQUE,
    region_slug TEXT NOT NULL,
    region_name TEXT NOT NULL,
    itinerary_json JSONB NOT NULL,
    status TEXT NOT NULL DEFAULT 'active',
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now()),

    CONSTRAINT rooms_invite_code_format_chk
        CHECK (invite_code ~ '^[A-Z0-9]{6}$'),
    CONSTRAINT rooms_pilot_region_chk
        CHECK (
            region_slug IN (
                'seochon-buamdong',
                'seongsu-seoulforest',
                'yeonnam-mangwon',
                'jamsil-songridangil',
                'ikseon-euljiro'
            )
        ),
    CONSTRAINT rooms_status_chk
        CHECK (status IN ('active', 'completed', 'archived'))
);

COMMENT ON TABLE public.rooms IS '동행자 여행 방 (6자리 초대 코드 및 확정된 일차별 동선 JSON 저장)';
COMMENT ON COLUMN public.rooms.invite_code IS '대문자 영숫자 6자리 초대 코드 (QR/URL 스킴/직접 입력 공용)';
COMMENT ON COLUMN public.rooms.region_slug IS '서울 5개 파일럿 권역 슬러그';
COMMENT ON COLUMN public.rooms.itinerary_json IS '확정된 RoutePlan 일차별 동선 전체 JSON';

CREATE INDEX IF NOT EXISTS idx_rooms_invite_code
    ON public.rooms (invite_code);

CREATE INDEX IF NOT EXISTS idx_rooms_created_at
    ON public.rooms (created_at DESC);

-- ============================================================================
-- 2. room_members: 방 참여 동행자 테이블
--    - 방 ID, 멤버 닉네임, 방장 여부
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.room_members (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    room_id UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
    nickname TEXT NOT NULL,
    is_host BOOLEAN NOT NULL DEFAULT false,
    joined_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now()),

    CONSTRAINT room_members_nickname_not_blank_chk
        CHECK (char_length(btrim(nickname)) BETWEEN 1 AND 24),
    CONSTRAINT room_members_unique_nickname_per_room
        UNIQUE (room_id, nickname)
);

COMMENT ON TABLE public.room_members IS '동행자 방 참여 멤버 목록';
COMMENT ON COLUMN public.room_members.is_host IS '방 생성자(방장) 여부';

CREATE INDEX IF NOT EXISTS idx_room_members_room_id
    ON public.room_members (room_id, joined_at ASC);

-- ============================================================================
-- 3. room_missions: 실시간 동기화 미션 보드 테이블
--    - 방 ID, 장소 ID, 미션 내용, 완료 여부, 완료한 멤버, 완료 시각
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.room_missions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    room_id UUID NOT NULL REFERENCES public.rooms(id) ON DELETE CASCADE,
    day_number INTEGER NOT NULL DEFAULT 1,
    stop_order INTEGER NOT NULL DEFAULT 1,
    place_id TEXT NOT NULL,
    place_name TEXT NOT NULL,
    category TEXT NOT NULL DEFAULT 'attraction',
    mission_content TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending',
    is_completed BOOLEAN NOT NULL DEFAULT false,
    completed_by TEXT,
    completed_at TIMESTAMPTZ,
    skip_reason TEXT,
    skipped_by TEXT,
    skipped_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now()),

    CONSTRAINT room_missions_day_positive_chk CHECK (day_number >= 1),
    CONSTRAINT room_missions_order_positive_chk CHECK (stop_order >= 1),
    CONSTRAINT room_missions_category_chk CHECK (category IN ('attraction', 'cafe', 'restaurant')),
    CONSTRAINT room_missions_status_chk CHECK (status IN ('pending', 'completed', 'skipped')),
    CONSTRAINT room_missions_skip_reason_len_chk CHECK (skip_reason IS NULL OR char_length(btrim(skip_reason)) <= 120),
    CONSTRAINT room_missions_completion_consistency_chk
        CHECK (
            (
                status = 'pending'
                AND is_completed = false
                AND completed_by IS NULL
                AND completed_at IS NULL
                AND skipped_by IS NULL
                AND skipped_at IS NULL
                AND skip_reason IS NULL
            )
            OR
            (
                status = 'completed'
                AND is_completed = true
                AND completed_by IS NOT NULL
                AND completed_at IS NOT NULL
                AND skipped_by IS NULL
                AND skipped_at IS NULL
                AND skip_reason IS NULL
            )
            OR
            (
                status = 'skipped'
                AND is_completed = false
                AND completed_by IS NULL
                AND completed_at IS NULL
                AND skipped_at IS NOT NULL
            )
        ),
    CONSTRAINT room_missions_unique_stop_per_room
        UNIQUE (room_id, day_number, place_id)
);

-- 기존 room_missions 테이블이 선행 버전으로 이미 생성되어 있을 때도 반복 실행 안전 보장
ALTER TABLE public.room_missions
    ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'pending',
    ADD COLUMN IF NOT EXISTS skip_reason TEXT,
    ADD COLUMN IF NOT EXISTS skipped_by TEXT,
    ADD COLUMN IF NOT EXISTS skipped_at TIMESTAMPTZ;

UPDATE public.room_missions
SET status = 'completed'
WHERE status = 'pending' AND is_completed = true;

ALTER TABLE public.room_missions
    DROP CONSTRAINT IF EXISTS room_missions_status_chk;
ALTER TABLE public.room_missions
    ADD CONSTRAINT room_missions_status_chk
        CHECK (status IN ('pending', 'completed', 'skipped'));

ALTER TABLE public.room_missions
    DROP CONSTRAINT IF EXISTS room_missions_skip_reason_len_chk;
ALTER TABLE public.room_missions
    ADD CONSTRAINT room_missions_skip_reason_len_chk
        CHECK (skip_reason IS NULL OR char_length(btrim(skip_reason)) <= 120);

ALTER TABLE public.room_missions
    DROP CONSTRAINT IF EXISTS room_missions_completion_consistency_chk;
ALTER TABLE public.room_missions
    ADD CONSTRAINT room_missions_completion_consistency_chk
        CHECK (
            (
                status = 'pending'
                AND is_completed = false
                AND completed_by IS NULL
                AND completed_at IS NULL
                AND skipped_by IS NULL
                AND skipped_at IS NULL
                AND skip_reason IS NULL
            )
            OR
            (
                status = 'completed'
                AND is_completed = true
                AND completed_by IS NOT NULL
                AND completed_at IS NOT NULL
                AND skipped_by IS NULL
                AND skipped_at IS NULL
                AND skip_reason IS NULL
            )
            OR
            (
                status = 'skipped'
                AND is_completed = false
                AND completed_by IS NULL
                AND completed_at IS NULL
                AND skipped_at IS NOT NULL
            )
        );

COMMENT ON TABLE public.room_missions IS '방별 장소 미션 및 실시간 완료/건너뛰기 상태';
COMMENT ON COLUMN public.room_missions.place_id IS '자체 시드 DB 장소 식별자 (예: seochon-daelim-museum)';
COMMENT ON COLUMN public.room_missions.mission_content IS '장소별 수행 미션 설명';
COMMENT ON COLUMN public.room_missions.status IS '미션 진행 상태 (pending: 대기, completed: 완료, skipped: 건너뜀)';
COMMENT ON COLUMN public.room_missions.completed_by IS '미션을 완료한 동행자 닉네임';
COMMENT ON COLUMN public.room_missions.completed_at IS '미션 완료 시각 (UTC)';
COMMENT ON COLUMN public.room_missions.skip_reason IS '건너뛰기 사유 (선택, 예: 휴무/웨이팅, 일정 변경)';
COMMENT ON COLUMN public.room_missions.skipped_by IS '미션 건너뛰기를 선택한 동행자 닉네임 (선택)';
COMMENT ON COLUMN public.room_missions.skipped_at IS '미션 건너뛰기 시각 (UTC)';

CREATE INDEX IF NOT EXISTS idx_room_missions_room_day_order
    ON public.room_missions (room_id, day_number ASC, stop_order ASC);

CREATE INDEX IF NOT EXISTS idx_room_missions_room_status
    ON public.room_missions (room_id, status);

-- ============================================================================
-- 4. updated_at 자동 갱신 트리거
-- ============================================================================
CREATE OR REPLACE FUNCTION public.set_updated_at_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = timezone('utc', now());
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_rooms_set_updated_at ON public.rooms;
CREATE TRIGGER trg_rooms_set_updated_at
    BEFORE UPDATE ON public.rooms
    FOR EACH ROW
    EXECUTE FUNCTION public.set_updated_at_timestamp();

DROP TRIGGER IF EXISTS trg_room_missions_set_updated_at ON public.room_missions;
CREATE TRIGGER trg_room_missions_set_updated_at
    BEFORE UPDATE ON public.room_missions
    FOR EACH ROW
    EXECUTE FUNCTION public.set_updated_at_timestamp();

CREATE OR REPLACE FUNCTION public.sync_room_mission_status()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.skip_reason IS NOT NULL THEN
        NEW.skip_reason := NULLIF(btrim(NEW.skip_reason), '');
    END IF;
    IF NEW.skipped_by IS NOT NULL THEN
        NEW.skipped_by := NULLIF(btrim(NEW.skipped_by), '');
    END IF;

    IF TG_OP = 'INSERT' THEN
        IF NEW.status = 'skipped' THEN
            NEW.is_completed := false;
            NEW.completed_by := NULL;
            NEW.completed_at := NULL;
            NEW.skipped_at := COALESCE(NEW.skipped_at, timezone('utc', now()));
        ELSIF NEW.status = 'completed' OR NEW.is_completed = true THEN
            NEW.status := 'completed';
            NEW.is_completed := true;
            NEW.completed_by := COALESCE(NULLIF(btrim(NEW.completed_by), ''), '동행자');
            NEW.completed_at := COALESCE(NEW.completed_at, timezone('utc', now()));
            NEW.skip_reason := NULL;
            NEW.skipped_by := NULL;
            NEW.skipped_at := NULL;
        ELSE
            NEW.status := 'pending';
            NEW.is_completed := false;
            NEW.completed_by := NULL;
            NEW.completed_at := NULL;
            NEW.skip_reason := NULL;
            NEW.skipped_by := NULL;
            NEW.skipped_at := NULL;
        END IF;
        RETURN NEW;
    END IF;

    IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF NEW.status = 'skipped' THEN
            NEW.is_completed := false;
            NEW.completed_by := NULL;
            NEW.completed_at := NULL;
            NEW.skipped_at := COALESCE(NEW.skipped_at, timezone('utc', now()));
        ELSIF NEW.status = 'completed' THEN
            NEW.is_completed := true;
            NEW.completed_by := COALESCE(NULLIF(btrim(NEW.completed_by), ''), '동행자');
            NEW.completed_at := COALESCE(NEW.completed_at, timezone('utc', now()));
            NEW.skip_reason := NULL;
            NEW.skipped_by := NULL;
            NEW.skipped_at := NULL;
        ELSE
            NEW.status := 'pending';
            NEW.is_completed := false;
            NEW.completed_by := NULL;
            NEW.completed_at := NULL;
            NEW.skip_reason := NULL;
            NEW.skipped_by := NULL;
            NEW.skipped_at := NULL;
        END IF;
    ELSIF NEW.is_completed IS DISTINCT FROM OLD.is_completed THEN
        IF NEW.is_completed = true THEN
            NEW.status := 'completed';
            NEW.completed_by := COALESCE(NULLIF(btrim(NEW.completed_by), ''), '동행자');
            NEW.completed_at := COALESCE(NEW.completed_at, timezone('utc', now()));
            NEW.skip_reason := NULL;
            NEW.skipped_by := NULL;
            NEW.skipped_at := NULL;
        ELSE
            NEW.status := 'pending';
            NEW.completed_by := NULL;
            NEW.completed_at := NULL;
            NEW.skip_reason := NULL;
            NEW.skipped_by := NULL;
            NEW.skipped_at := NULL;
        END IF;
    ELSIF NEW.status = 'skipped' THEN
        NEW.is_completed := false;
        NEW.completed_by := NULL;
        NEW.completed_at := NULL;
        NEW.skipped_at := COALESCE(NEW.skipped_at, OLD.skipped_at, timezone('utc', now()));
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_room_missions_sync_status ON public.room_missions;
CREATE TRIGGER trg_room_missions_sync_status
    BEFORE INSERT OR UPDATE ON public.room_missions
    FOR EACH ROW
    EXECUTE FUNCTION public.sync_room_mission_status();

-- ============================================================================
-- 5. Supabase Realtime 활성화 (room_missions 및 room_members)
--    - REPLICA IDENTITY FULL: UPDATE/DELETE 이벤트 페이로드에 전체 행 포함
--    - supabase_realtime publication 에 테이블 등록
-- ============================================================================
ALTER TABLE public.room_missions REPLICA IDENTITY FULL;
ALTER TABLE public.room_members REPLICA IDENTITY FULL;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
        IF NOT EXISTS (
            SELECT 1
            FROM pg_publication_tables
            WHERE pubname = 'supabase_realtime'
              AND schemaname = 'public'
              AND tablename = 'room_missions'
        ) THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE public.room_missions;
        END IF;

        IF NOT EXISTS (
            SELECT 1
            FROM pg_publication_tables
            WHERE pubname = 'supabase_realtime'
              AND schemaname = 'public'
              AND tablename = 'room_members'
        ) THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE public.room_members;
        END IF;
    END IF;
END $$;

-- ============================================================================
-- 6. 역할별 테이블 기본 권한(GRANT) 및 Row Level Security (RLS) 정책
--    파일럿 MVP 단계에서는 6자리 초대 코드 기반 즉시 입장을 지원하기 위해
--    anon / authenticated 역할에 필요한 최소 권한(SELECT/INSERT/UPDATE)을 허용합니다.
--    추후 Supabase Auth 익명/소셜 로그인 연동 시 auth.uid() 기반 방 멤버 검증으로
--    정책을 손쉽게 강화할 수 있습니다.
-- ============================================================================
GRANT USAGE ON SCHEMA public TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.rooms TO anon, authenticated;
GRANT SELECT, INSERT ON TABLE public.room_members TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.room_missions TO anon, authenticated;

ALTER TABLE public.rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_missions ENABLE ROW LEVEL SECURITY;

-- rooms 정책
DROP POLICY IF EXISTS "rooms_select_by_invite" ON public.rooms;
CREATE POLICY "rooms_select_by_invite"
    ON public.rooms
    FOR SELECT
    TO anon, authenticated
    USING (true);

DROP POLICY IF EXISTS "rooms_insert_open" ON public.rooms;
CREATE POLICY "rooms_insert_open"
    ON public.rooms
    FOR INSERT
    TO anon, authenticated
    WITH CHECK (invite_code ~ '^[A-Z0-9]{6}$');

DROP POLICY IF EXISTS "rooms_update_status" ON public.rooms;
CREATE POLICY "rooms_update_status"
    ON public.rooms
    FOR UPDATE
    TO anon, authenticated
    USING (true)
    WITH CHECK (status IN ('active', 'completed', 'archived'));

-- room_members 정책
DROP POLICY IF EXISTS "room_members_select_all" ON public.room_members;
CREATE POLICY "room_members_select_all"
    ON public.room_members
    FOR SELECT
    TO anon, authenticated
    USING (true);

DROP POLICY IF EXISTS "room_members_insert_join" ON public.room_members;
CREATE POLICY "room_members_insert_join"
    ON public.room_members
    FOR INSERT
    TO anon, authenticated
    WITH CHECK (char_length(btrim(nickname)) BETWEEN 1 AND 24);

-- room_missions 정책
DROP POLICY IF EXISTS "room_missions_select_all" ON public.room_missions;
CREATE POLICY "room_missions_select_all"
    ON public.room_missions
    FOR SELECT
    TO anon, authenticated
    USING (true);

DROP POLICY IF EXISTS "room_missions_insert_seed" ON public.room_missions;
CREATE POLICY "room_missions_insert_seed"
    ON public.room_missions
    FOR INSERT
    TO anon, authenticated
    WITH CHECK (char_length(btrim(mission_content)) > 0);

DROP POLICY IF EXISTS "room_missions_update_completion" ON public.room_missions;
CREATE POLICY "room_missions_update_completion"
    ON public.room_missions
    FOR UPDATE
    TO anon, authenticated
    USING (true)
    WITH CHECK (
        (
            status = 'pending'
            AND is_completed = false
            AND completed_by IS NULL
            AND completed_at IS NULL
            AND skipped_by IS NULL
            AND skipped_at IS NULL
            AND skip_reason IS NULL
        )
        OR
        (
            status = 'completed'
            AND is_completed = true
            AND completed_by IS NOT NULL
            AND completed_at IS NOT NULL
            AND skipped_by IS NULL
            AND skipped_at IS NULL
            AND skip_reason IS NULL
        )
        OR
        (
            status = 'skipped'
            AND is_completed = false
            AND completed_by IS NULL
            AND completed_at IS NULL
            AND skipped_at IS NOT NULL
        )
    );

-- PostgREST 스키마 캐시 즉시 갱신 (테이블 생성 직후 404/PGRST205 방지)
NOTIFY pgrst, 'reload schema';
