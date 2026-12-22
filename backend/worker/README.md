# StickerBridge Worker

iOS 앱의 스티커 가져오기를 돕는 Cloudflare Worker입니다. Telegram Bot API로 공개 팩을 조회해 정규화한 목록을 주고, 팩에 속한 파일을 중계합니다. 추천 팩 목록(갤러리)도 제공합니다.

- Bot Token, Telegram `file_id`, 토큰이 든 URL은 응답과 로그에 나가지 않습니다. 항목 ID는 `SHA-256(file_unique_id)`입니다.
- 임의 URL이나 `file_id`를 받는 프록시가 아닙니다. 파일은 해당 팩에 속한 것만 내려줍니다.
- 정지 이미지, TGS, WebM 원본을 중계하고 헤더 서명만 확인합니다. 변환과 디코딩 검증은 앱이 합니다. 마스크와 custom emoji 팩은 원본을 거부합니다.

## API

설치된 앱이 이미 배포된 서버와 통신하므로 경로, 필드, 상태 코드, 오류 코드, 토큰 형식을 바꾸지 않습니다.

| 요청 | 인증 | 응답 | IP별 제한 |
| --- | --- | --- | --- |
| `POST /v1/session` | 없음 | `token`, `expiresAt`(Unix 초) | `PACK_LIMIT` |
| `GET /v1/packs/{name}` | 필요 | 팩 정보와 스티커 목록. `?refresh=1`은 캐시를 건너뜁니다 | `PACK_LIMIT` |
| `GET /v1/packs/{name}/assets/{id}?variant=original\|thumbnail` | 필요 | 파일 본문 | `ASSET_LIMIT` |
| `GET /v1/gallery` | 필요 | 추천 팩 목록 | `PACK_LIMIT` |

갤러리 응답은 아래 형식입니다. `packs`의 순서가 화면 순서이고, `revision`은 `name`들을 줄바꿈으로 이은 문자열의 SHA-256입니다. 앱은 이 값과 이름 형식을 검사해서 어긋나면 마지막 정상 목록을 유지합니다.

```json
{"schemaVersion": 1, "revision": "<64자리 16진수>", "packs": [{"name": "sample_pack", "link": "https://t.me/addstickers/sample_pack"}]}
```

오류는 `{"error":{"code":"…","retryable":false}}` 형식이고, 429에는 `Retry-After`가 붙습니다.

| 상태 | 코드 |
| --- | --- |
| 400 / 401 / 405 | `invalid_request` / `unauthorized` / `method_not_allowed` |
| 404 | `pack_unavailable`, `asset_unavailable` |
| 413 / 415 | `file_too_large` / `unsupported_format` |
| 429 | `rate_limited`, `upstream_rate_limited` |
| 502 | `upstream_unavailable`, `timeout`, `invalid_upstream`, `upstream_redirect`, `telegram_auth_failed` |
| 503 | `server_not_configured`, `gallery_not_configured`, `gallery_catalog_invalid` |

## 세션

앱 사용자는 주소나 키를 입력하지 않습니다. 앱이 `POST /v1/session`으로 1시간짜리 토큰을 받아 `Authorization: Bearer <토큰>`으로 보내고, 만료가 가까우면 새로 받습니다.

- 토큰은 `sb1.<만료 시각>.<UUID>.<서명>`입니다. 서명은 `ACCESS_KEY`에서 만든 키로 앞부분 전체를 HMAC-SHA256한 값이며, 서버는 토큰을 저장하지 않습니다.
- `ACCESS_KEY`를 바꾸면 발급된 토큰이 모두 무효가 되고, 앱은 401을 받으면 한 번 다시 발급받습니다.
- `Bearer <ACCESS_KEY>`를 직접 보내도 인증됩니다. 운영자 확인용이므로 앱에 넣지 않습니다.
- 세션은 앱의 진위를 증명하지 않습니다. 누구나 발급받을 수 있고, 남용은 IP별 제한으로만 줄입니다.

## 설정

| 이름 | 종류 | 용도 |
| --- | --- | --- |
| `BOT_TOKEN` | Secret | Telegram Bot Token |
| `ACCESS_KEY` | Secret | 세션 서명과 운영자 인증. 무작위 24~256자, Bot Token과 다른 값 |
| `PUBLIC_IMPORT_ENABLED` | 변수 | `"true"`일 때만 세션을 발급하고 받아들입니다 |
| `PACK_LIMIT` | 제한 20회/분 | 세션, 팩, 갤러리 요청 |
| `ASSET_LIMIT` | 제한 240회/분 | 파일 요청 |
| `METADATA_LIMIT` | 제한 60회/분 | 캐시에 없어 실제로 나가는 `getStickerSet` 호출. 없어도 동작합니다 |
| `GALLERY_CATALOG` | KV | 추천 팩 목록. 없으면 갤러리만 503입니다 |

Secret이나 `PACK_LIMIT`, `ASSET_LIMIT`이 없으면 모든 요청이 503 `server_not_configured`입니다. Secret은 `npx wrangler secret put <이름>`의 입력 창에 직접 넣고, 명령행이나 Git에 남기지 않습니다. 제한의 `namespace_id`는 Cloudflare 계정 안에서 겹치지 않아야 합니다.

- 제한은 Cloudflare 위치별로 세므로 전체 비용의 상한이 아닙니다. IPv6는 앞 64비트가 같으면 한 사용자로 셉니다.
- 팩 정보는 10분, 파일은 24시간 캐시합니다. 캐시된 팩에 없는 파일 ID가 오면 사본이 60초보다 오래됐을 때만 Telegram에 다시 확인합니다.
- 팩 정보는 2MiB, 파일은 20MiB, TGS는 64KiB까지 받습니다. Telegram의 리다이렉트는 따라가지 않습니다.

## 검사

Node 24 이상이 필요합니다. 저장소 루트에서 실행하면 의존성 설치, 타입 검사, 테스트까지 끝납니다.

```sh
cd backend/worker && npx --yes pnpm@11.25.0 install --frozen-lockfile && npm run check
```

설치한 뒤에는 `npm run check`만 실행하면 됩니다. 잠금 파일이 pnpm용이므로 `npm install`과 `npm ci`는 쓰지 않습니다. 테스트는 가짜 Telegram 응답만 쓰며, `runtime.test.mjs`는 로컬 workerd에서 실제 진입점을 실행합니다. Miniflare는 Wrangler가 쓰는 버전과 맞춰 함께 올립니다.

## 배포

main에 푸시해도 배포되지 않습니다. 이 폴더에서 직접 실행합니다.

```sh
npx wrangler login           # 처음 한 번
npm run check:bundle         # 업로드하지 않고 번들만 확인
npx wrangler deploy
npx wrangler tail            # 5xx 오류의 stage, code, upstreamStatus, failureKind 확인
```

`METADATA_LIMIT`은 캐시가 동작한다는 전제로 정한 값입니다. 처음 적용하거나 주소를 바꾸기 전에, 운영 서버에서 같은 팩을 `refresh` 없이 몇 초 간격으로 두 번 조회해 `fetchedAt`이 같은지 확인합니다. 매번 바뀌면 캐시가 동작하지 않는 것이고, 파일 요청마다 `getStickerSet`이 나가 가져오기가 분당 60개로 묶입니다. 이때는 `METADATA_LIMIT`을 빼거나 `ASSET_LIMIT`만큼 올립니다.

**되돌리기**: `npx wrangler deployments list`로 이전 버전을 찾아 `npx wrangler rollback <version-id>`를 실행합니다. KV의 갤러리 목록은 되돌아가지 않습니다. 되돌린 뒤에는 `PUBLIC_IMPORT_ENABLED`가 원하는 값인지 확인합니다.

**긴급 차단**: `wrangler.jsonc`의 `PUBLIC_IMPORT_ENABLED`를 `"false"`로 바꿔 배포합니다. 새 세션은 400, 이미 발급된 토큰은 401이 되고 `ACCESS_KEY` 직접 인증만 남습니다. `ACCESS_KEY` 교체만으로는 앱이 새 토큰을 받으므로 차단되지 않습니다.

## 갤러리 목록 편집

Cloudflare Dashboard → Storage & databases → KV → **GALLERY_CATALOG** → KV Pairs에서 `recommended-packs` 값을 고칩니다. 앱이나 Worker를 다시 배포할 필요가 없습니다.

- 한 줄에 `https://t.me/addstickers/<name>` 하나씩 적습니다. 줄 순서가 갤러리 순서이고, 같은 팩은 처음 한 번만 나옵니다. 최대 200개, 64KiB입니다.
- 잘못된 줄이 하나라도 있으면 전체가 503 `gallery_catalog_invalid`가 되고, 앱은 마지막 정상 목록을 유지합니다.
- 모두 숨기려면 빈 값으로 저장합니다. 키를 지우면 503 `gallery_not_configured`입니다.
- 반영에는 60초 이상 걸릴 수 있습니다.

## 코드 구조

- `src/index.ts`: Worker 진입점. `src/app.ts`: 설정 확인, 인증, 라우팅, 공통 오류 처리
- `src/features/`: `packs`(팩과 파일), `gallery`(추천 목록), `sessions`(세션 발급과 검증)
- `src/integrations/telegram/`: Bot API 호출, 파일 다운로드, 크기 제한
- `src/platform/`: 응답, 캐시, 해시, 클라이언트 키, 요청 제한, Worker 타입
- `test/`: 기능별 테스트. `test/support/`는 공용 도구

앱 쪽 요청 코드는 `TelegramSticker/Core/Networking/`에 있고, 전체 구조는 [File-structure.md](../../File-structure.md)에 있습니다.
