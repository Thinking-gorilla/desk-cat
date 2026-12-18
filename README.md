# 바닥 고양이 (DeskCat)

맥 화면 아래쪽을 돌아다니는 고양이. Swift(AppKit)로 만든 메뉴 막대 앱이며 macOS 14 이상에서 동작한다.

## 설치

1. [Releases](https://github.com/Thinking-gorilla/desk-cat/releases/latest)에서 `DeskCat-1.0.dmg`를 내려받아 연다.
2. `DeskCat`을 `Applications` 폴더로 끌어다 놓고 실행한다.
3. 애플 공증을 받지 않은 앱이라 처음 한 번은 막힌다. **시스템 설정 → 개인정보 보호 및 보안** 아래쪽에서 **그래도 열기**를 누른다.

끄려면 메뉴 막대의 고양이 아이콘 → 종료.

직접 빌드하기(Xcode 명령줄 도구 필요):

```sh
./build.sh run     # build/DeskCat.app 을 만들고 실행
./build.sh dmg     # 애플 실리콘·인텔 겸용 설치 파일
```

## 사용법

- 클릭하면 쓰다듬기, 드래그하면 들어 올리기, 놓으면 떨어진다. 고양이 몸이 아닌 곳의 클릭은 아래 앱으로 통과한다.
- 메뉴 막대 또는 고양이 우클릭 → **고양이 외형**에서 실사풍, 애니메이션풍, 꼬마 탐험가와 그림책풍 고양이 다섯 마리를 고를 수 있다. 선택한 외형은 앱을 다시 열어도 유지된다.
- 고양이 우클릭 또는 메뉴 막대의 고양이 아이콘: 숨기기, 커서 따라오기, 레이저 놀이, 창 위로 올라가기, 하루 리듬 따르기, 쉬는 시간 알림, 시키기(산책·우다다·창에 올라가기·쩝쩝·그루밍·기지개·낮잠), 크기, 로그인할 때 실행, 종료.
- Dock이 보이면 그 위로 뛰어오르고, 전체 화면처럼 Dock이 없으면 화면 맨 아래로 다닌다.
- 창 위 산책: 가려지지 않은 창 윗변에 올라선다. 창을 끌면 실려 가고, 닫으면 떨어진다. 전체 화면 앱 위에는 올라설 자리가 없다.
- 고양이는 가끔 귀를 쫑긋하고, 가까이 멈춘 커서의 냄새를 맡는다. 바닥이나 Dock에서는 배를 보이고 구르거나 제 꼬리를 쫓고, 창 위에서는 가장자리로 걸어가 아래를 내려다본다. **시키기** 메뉴에서도 현재 위치에 맞는 동작을 골라 볼 수 있다.
- 레이저 놀이: 켜면 커서에 빨간 점이 붙는다. 쫓아와 웅크렸다가 덮치고, 점이 5초 멈춰 있으면 흥미를 잃는다.
- 쉬는 시간 알림(기본 1시간): 입력이 5분 넘게 없으면 쉰 것으로 보고 처음부터 다시 잰다. 고양이를 숨긴 동안에는 알리지 않는다.
- Jira와 GitHub 업무는 Mac 현지 시각으로 매일 오전 9시부터 오후 6시 전까지 10분 간격으로 확인한다. **지금 확인하기**는 운영 시간과 관계없이 직접 조회한다.
- 하루 리듬: 하루의 대부분을 잔다. 아침 6~10시와 저녁 17~23시에만 조금 활발하고 가끔 우다다를 한다.

## 구조

| 파일 | 내용 |
|---|---|
| `Sources/Cat.swift` | 행동과 물리(화면과 무관) |
| `Sources/World.swift` | 바닥, Dock, 올라설 수 있는 창 구간 계산 |
| `Sources/Habits.swift` | 시간대별로 무엇을 얼마나 자주 하는지 |
| `Sources/BreakTimer.swift` | 쉬지 않고 일한 시간 |
| `Sources/Desktop.swift` | 실제 Dock과 창 위치 읽기(제목·내용은 읽지 않는다) |
| `Sources/Overlays.swift` | 레이저 점, 말풍선 |
| `Sources/CatView.swift` | 그림 불러오기, 그리기, 마우스 입력 |
| `Sources/main.swift` | 앱 시작, 매 프레임 진행, 메뉴 |
| `tests/run.sh` | 화면 없이 행동 검사 |
| `art/gen.sh`, `art/prompts/` | Codex로 원본 그림 생성 |
| `art/build.py` | 원본 → 프레임. 배경 제거, 털 색조 맞춤, 걷기·숨쉬기 움직임 계산 |
| `art/build_styles.py` | `art/styles/`의 외형 시트를 `Resources/cat-styles/`의 앱용 프레임으로 변환 |
| `art/build_gestures.py` | 새 자세 시트와 기본 프레임으로 귀·킁킁·구르기·꼬리 쫓기·빼꼼 프레임 생성 |

외형 시트를 바꾼 뒤 `uv run --with pillow,numpy,opencv-python-headless art/build_styles.py`를 실행하고 앱을 다시 빌드한다. 특정 외형만 바꿨다면 명령 끝에 해당 외형의 폴더 이름을 붙인다. 기존 자세 기준을 바꿀 때는 먼저 `uv run --with pillow,numpy,scipy art/build.py`를 실행한다.
기본 프레임이나 새 자세 시트를 바꾼 뒤에는 `uv run --with pillow,numpy,opencv-python-headless art/build_gestures.py`로 새 동작 프레임도 갱신한다.

실사풍, 애니메이션풍, 꼬마 탐험가는 같은 집고양이 사진을 참고했다. 그림책풍 외형은 첨부된 고양이 삽화의 크레용 질감과 과장된 실루엣을 참고했다. 외형 시트는 `art/styles/`, 제작 프롬프트는 `art/styles/prompts.md`에 있다. 원본 사진(`art/raw/photo.png`)은 저장소에 올리지 않는다. 아래는 각 외형이 사용하는 자세 기준의 제작 방식이다.
- 걷기: `base.png` 한 장의 네 다리를 관절로 움직인다. `walkA.png`·`walkB.png`(AI가 그린 걷기)는 장면마다 고개와 다리 순서가 달라 쓰지 않는다.
- 앉기: `front.png`에서 눈·입·꼬리 등 바뀐 부분만 `sit1~10.png`(8~10은 쩝쩝거리기)에서 가져온다. 꼬리를 세운 `sit4`는 아직 쓰지 않는다.
- 사냥: `stalk.png`(엉덩이 부분만 흔들어 8장), `swat.png`.
- 돌아서기·일어서기: `turn1.png`, `turn2.png`, `rise.png`. 꼬리 고리 무늬는 `TAIL_CONTRAST`로 몸통 세기에 맞춘다.

확인용 실행: `open build/DeskCat.app --args --do climb`, `--laser`, `-breakMinutes 0.05`.

Dock 위치는 비공개 함수 `CoreDockGetRect`로 읽는다. 없어지면 고양이는 화면 맨 아래로만 다닌다.
