-- ============================================================================
-- TravelMission: 공공데이터포털 TourAPI 4.0 사전 적재 장소·미션 테이블 (places)
-- Supabase PostgreSQL Schema + Indexes + Trigger + Row Level Security (RLS)
-- ============================================================================
-- 실행 방법:
--   Supabase Dashboard > SQL Editor 에서 이 파일 전체를 복사해 실행하세요.
--   반복 실행해도 안전하도록 IF NOT EXISTS / DROP POLICY IF EXISTS 구문을 사용합니다.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.places (
    id TEXT PRIMARY KEY,
    tour_content_id TEXT UNIQUE,
    tour_content_type_id TEXT,
    source TEXT NOT NULL DEFAULT 'tour_api_4.0',
    area_code TEXT,
    sigungu_code TEXT,
    region_slug TEXT NOT NULL,
    cluster TEXT NOT NULL,
    name TEXT NOT NULL,
    category TEXT NOT NULL,
    meal_slot TEXT,
    lat DOUBLE PRECISION NOT NULL,
    lng DOUBLE PRECISION NOT NULL,
    address TEXT NOT NULL DEFAULT '',
    image_url TEXT,
    stay_minutes INTEGER NOT NULL DEFAULT 60,
    parking_walk_min INTEGER,
    parking_note TEXT NOT NULL DEFAULT '인근 공영주차장 이용',
    walk_difficulty TEXT NOT NULL DEFAULT 'easy',
    operating_hours TEXT NOT NULL DEFAULT '10:00-21:00',
    closed_days JSONB NOT NULL DEFAULT '[]'::jsonb,
    break_time TEXT,
    is_large_venue BOOLEAN NOT NULL DEFAULT false,
    signature TEXT NOT NULL DEFAULT '',
    description TEXT NOT NULL DEFAULT '',
    tags JSONB NOT NULL DEFAULT '[]'::jsonb,
    mission_prompts JSONB NOT NULL DEFAULT '[]'::jsonb,
    raw_operating_hours TEXT,
    raw_closed_days TEXT,
    raw_parking TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc', now()),

    CONSTRAINT places_category_chk
        CHECK (category IN ('attraction', 'cafe', 'restaurant')),
    CONSTRAINT places_meal_slot_chk
        CHECK (meal_slot IS NULL OR meal_slot IN ('lunch', 'dinner', 'both')),
    CONSTRAINT places_walk_difficulty_chk
        CHECK (walk_difficulty IN ('easy', 'moderate', 'hill')),
    CONSTRAINT places_lat_kr_chk
        CHECK (lat BETWEEN 33.0 AND 38.7),
    CONSTRAINT places_lng_kr_chk
        CHECK (lng BETWEEN 124.5 AND 132.0),
    CONSTRAINT places_stay_minutes_chk
        CHECK (stay_minutes BETWEEN 15 AND 240),
    CONSTRAINT places_parking_walk_min_chk
        CHECK (parking_walk_min IS NULL OR (parking_walk_min BETWEEN 0 AND 30))
);

COMMENT ON TABLE public.places IS '한국관광공사 TourAPI 4.0 기반 사전 적재(ETL) 여행지 및 AI 사전 생성 사진 미션 카탈로그';
COMMENT ON COLUMN public.places.id IS '앱/동선 엔진 호환 장소 고유 슬러그 ID (예: tour-seochon-126508)';
COMMENT ON COLUMN public.places.tour_content_id IS 'TourAPI 4.0 contentid (중복 방지 upsert 기준 키)';
COMMENT ON COLUMN public.places.mission_prompts IS 'Gemini 3.5 Flash-Lite로 1회 사전 생성된 현장 사진 미션 문구 배열 (2~3개)';

CREATE INDEX IF NOT EXISTS idx_places_region_category
    ON public.places (region_slug, category);

CREATE INDEX IF NOT EXISTS idx_places_area_sigungu
    ON public.places (area_code, sigungu_code);

CREATE INDEX IF NOT EXISTS idx_places_coords
    ON public.places (lat, lng);

CREATE OR REPLACE FUNCTION public.set_updated_at_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = timezone('utc', now());
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_places_set_updated_at ON public.places;
CREATE TRIGGER trg_places_set_updated_at
    BEFORE UPDATE ON public.places
    FOR EACH ROW
    EXECUTE FUNCTION public.set_updated_at_timestamp();

ALTER TABLE public.places ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "places_select_public" ON public.places;
CREATE POLICY "places_select_public"
    ON public.places
    FOR SELECT
    TO anon, authenticated
    USING (true);

GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.places TO service_role;
GRANT SELECT ON public.places TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
