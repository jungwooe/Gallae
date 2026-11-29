# TravelMission Project Rules & Architecture Guide

이 문서는 `travel-mission-app` 프로젝트의 핵심 아키텍처, 기술 스택, 운영 및 보안 규칙을 정의합니다. 모든 개발 및 에이전트 작업은 아래 규칙을 반드시 준수해야 합니다.

## 1. Monorepo 구조
- `/TravelMission`: iOS 클라이언트 앱
  - **기술 스택**: Swift + SwiftUI
  - **최소 지원 버전**: iOS 17+
  - **의존성 관리**: Swift Package Manager (SPM) 우선 사용
- `/backend`: 백엔드 API 및 미디어 처리 서버
  - **기술 스택**: Python FastAPI + Google OR-Tools + 시스템 FFmpeg

## 2. 파일럿 지역 및 데이터 정책
- **5개 핵심 파일럿 지역**은 서울 내 아래 5개 권역으로 한정한다:
  1. 서촌·부암동
  2. 성수·서울숲
  3. 연남·망원
  4. 잠실·송리단길
  5. 익선동·을지로
- 장소·미션 등 모든 지역 데이터는 **자체 시드 DB(Supabase PostgreSQL)**만 사용한다.
- **금지 사항**: 포털 크롤링이나 네이버 검색 API는 절대 사용하지 않는다.

## 3. 동행자 방 초대 방식
- 동행자 방 초대는 아래 세 가지 방식을 함께 사용한다:
  - QR코드
  - 6자리 방 코드
  - iOS 커스텀 URL 스킴

## 4. 실시간 동기화 및 미디어 스토리지
- 방 내 실시간 미션 동기화는 **Supabase Realtime**을 사용한다.
- 사용자가 업로드하는 사진 및 짧은 영상 파일은 **Cloudflare R2**에 저장한다.

## 5. 복기 영상 슬라이드쇼 합성
- 복기 영상 슬라이드쇼는 `/backend`의 **Python + 시스템 FFmpeg**로 합성한다.
- 합성이 완료된 최종 영상은 **Cloudflare R2**에 저장한다.

## 6. 보안 규칙
- `.env` 및 모든 API 키·자격 증명 파일은 반드시 `.gitignore`에 포함하여 GitHub 등 원격 저장소에 절대 업로드되지 않도록 한다.
- 환경 변수 예시가 필요한 경우 실제 비밀 값이 포함되지 않은 `.env.example` 템플릿만 커밋한다.

## 7. iOS / SwiftUI 스킬 준수 규칙
- 앞으로 `/TravelMission`의 모든 SwiftUI 화면을 작성·수정할 때는 `.agents/skills/swiftui-expert-skill`과 `.agents/skills/ios-design-agent-skill` 규칙을 함께 준수한다.
- 버튼, 토글, 카드 전환 등 사용자 상호작용(애니메이션·햅틱)을 구현할 때는 `.agents/skills/swiftui-microinteractions` 스킬 규칙을 적용한다.
