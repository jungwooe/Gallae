-- ============================================================================
-- Migration: room_missions 건너뛰기(skipped) 상태 및 선택적 사유 저장 지원
-- File: backend/supabase/migrations/20261203_add_room_missions_skipped_status.sql
-- ============================================================================
-- 목적:
--   1. 현장 휴무/웨이팅/일정 변경 등 변수로 미션을 건너뛸 수 있도록
--      public.room_missions 에 status('pending' | 'completed' | 'skipped'),
--      skip_reason, skipped_by, skipped_at 컬럼을 추가합니다.
--   2. 기존 is_completed/completed_by/completed_at 기반 iOS 클라이언트와의
--      100% 하위 호환성을 보장하기 위해 BEFORE INSERT/UPDATE 동기화 트리거를
--      추가합니다.
--   3. 반복 실행해도 안전하도록 IF NOT EXISTS / DROP ... IF EXISTS 구문을 사용합니다.
-- ============================================================================

-- 1. 신규 컬럼 추가
ALTER TABLE public.room_missions
    ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'pending',
    ADD COLUMN IF NOT EXISTS skip_reason TEXT,
    ADD COLUMN IF NOT EXISTS skipped_by TEXT,
    ADD COLUMN IF NOT EXISTS skipped_at TIMESTAMPTZ;

COMMENT ON COLUMN public.room_missions.status IS '미션 진행 상태 (pending: 대기, completed: 완료, skipped: 건너뜀)';
COMMENT ON COLUMN public.room_missions.skip_reason IS '건너뛰기 사유 (선택, 예: 휴무/웨이팅, 일정 변경)';
COMMENT ON COLUMN public.room_missions.skipped_by IS '미션 건너뛰기를 선택한 동행자 닉네임 (선택)';
COMMENT ON COLUMN public.room_missions.skipped_at IS '미션 건너뛰기 시각 (UTC)';

-- 2. 기존 레코드 상태 백필 (완료 행은 completed로 정합성 맞춤)
UPDATE public.room_missions
SET status = CASE
        WHEN is_completed = true THEN 'completed'
        ELSE 'pending'
    END
WHERE status = 'pending' AND is_completed = true;

-- 3. status <-> is_completed 하위 호환 동기화 트리거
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

    -- UPDATE 분기: status가 명시적으로 변경된 경우 우선 적용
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
    -- 기존 구버전 클라이언트가 is_completed만 갱신하는 경우 자동 동기화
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

-- 4. CHECK 제약 조건 갱신 (pending / completed / skipped 상호 배타적 일관성 보장)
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

CREATE INDEX IF NOT EXISTS idx_room_missions_room_status
    ON public.room_missions (room_id, status);

-- 5. RLS UPDATE 정책 갱신 (skipped 상태 전환 허용)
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

-- PostgREST 스키마 캐시 즉시 갱신
NOTIFY pgrst, 'reload schema';
