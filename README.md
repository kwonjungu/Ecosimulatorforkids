# 비온섬

직접 걸어 다니며 흔적을 읽는 생태계 섬 게임이다. 풀과 나무, 동물, 날씨, 물때가 서로 영향을 주며 움직인다. 아직 만드는 중이다.

## 실행

1. [Godot 4.8](https://godotengine.org/)을 준비한다.
2. 이 저장소를 받아 Godot에서 `project.godot`을 연다. 처음에는 에셋을 가져오느라 몇 분 걸린다.
3. 실행(F5)한다.

Forward+ 렌더러를 쓰므로 별도 그래픽카드가 있는 컴퓨터를 권한다. 처음 켤 때는 섬을 계산하느라 시간이 걸린다.

## 폴더

| 폴더 | 내용 |
|---|---|
| `core` `data` | 시뮬레이션과 기본 값 |
| `world` | 땅, 물길, 지형 |
| `ecology` | 식물과 동물의 삶 |
| `render` `shaders` `grove` | 화면과 숲 |
| `scenes` `player` `play` `ui` `audio` `persistence` | 놀이, 조작, 화면 글, 소리, 저장 |
| `assets` | 모델과 그림 |

## 라이선스

옮겨 쓴 오픈소스의 표시는 [THIRD_PARTY.md](THIRD_PARTY.md)에 있다. 게임 자체의 라이선스는 아직 정하지 않았다.
