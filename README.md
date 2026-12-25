<p align="center"><img src="docs/icon.png" width="168" alt="마블지가 말려 넘어가는 Pageflow 아이콘"></p>
<h1 align="center">Pageflow 페이지플로우</h1>
<p align="center">가지고 있는 문서를 책으로 만들어 꽂아 두고 읽는 맥용 리더</p>

![마블지 표지가 꽂힌 서재](docs/library.jpg)

PDF나 워드 파일을 끌어다 놓고 제목과 표지를 정하면 한 권의 책이 됩니다. 표지는 옛 책의 면지에 쓰던 마블지로, 책마다 물 위의 잉크를 계산해 새로 떠냅니다. 읽다가 모르는 말을 고르면 그 자리에서 뜻과 예문이 펼쳐집니다.

## 읽기

![낱말을 골라 뜻을 보는 화면](docs/reader.jpg)

- **형식** PDF, EPUB, DOCX, DOC, RTF, ODT, Markdown, TXT, HTML
- **쪽 배치** 펼친 면, 한 쪽, 스크롤. 글꼴·크기·줄 간격·여백과 다섯 가지 종이색을 고를 수 있습니다. PDF는 쪽 모양을 그대로 두고 종이색만 바꿉니다.
- **낱말 풀이** 낱말을 고르면 품사, 뜻, 예문, 발음이 나옵니다. `들여다보았다`는 `들여다보다`로, `went`는 `go`로 바꿔 찾습니다.
- **문맥 풀이** 그 문장 안에서 어떤 뜻인지 기기 안의 AI가 설명합니다.
- **하이라이트와 메모** 네 가지 색. 원본 파일은 고치지 않습니다.
- **단어장** 찾은 낱말을 문장과 함께 담고, 뜻을 가린 채 외울 수 있습니다.

## 서재

![책등으로 꽂힌 책장](docs/spines.jpg)

- 표지로도, 책등으로도 볼 수 있습니다.
- 표지에 달린 붉은 가름끈이 읽은 만큼 길어집니다.
- 책장을 만들어 나눠 꽂고, 마블지의 색과 무늬를 고르거나 그림을 표지로 쓸 수 있습니다.

![어두운 모드의 서재](docs/library-dark.jpg)

## 설치

[최신 릴리스](https://github.com/geonhee15/Pageflow/releases/latest)에서 DMG를 받아 Pageflow를 응용 프로그램 폴더로 끌어다 놓으세요. macOS 15 이상, Apple 실리콘과 인텔 맥에서 돕니다.

Apple 공증을 받지 않은 앱이라 처음 열 때 macOS가 막습니다. 경고를 닫은 뒤 **시스템 설정 → 개인정보 보호 및 보안**으로 가서 아래쪽의 **그래도 열기**를 누르면 됩니다. 한 번만 하면 됩니다.

### 직접 빌드하기

Swift 6.2 이상의 Command Line Tools가 필요합니다. Xcode는 없어도 됩니다.

```bash
git clone https://github.com/geonhee15/Pageflow.git
cd Pageflow
scripts/build-app.sh
open build/Pageflow.app
```

마음에 들면 `build/Pageflow.app`을 응용 프로그램 폴더로 옮기세요. 테스트는 `scripts/test.sh`로 돌리고, 배포용 DMG는 `scripts/release.sh`로 만듭니다.

## 뜻은 어디서 오나

| | 쓰는 것 | 필요한 것 |
|---|---|---|
| 뜻, 예문, 발음 | macOS에 들어 있는 사전 | 사전 앱의 설정에서 원하는 사전을 켜기 |
| 문맥 풀이 | Apple Intelligence | macOS 26 이상, Apple Intelligence 켜기 |
| | 또는 [Ollama](https://ollama.com) | 이 맥에서 도는 모델. 설정에서 고르기 |
| 번역 | macOS 번역 | 처음 쓸 때 언어 내려받기 |

책의 내용은 맥을 떠나지 않습니다. 서버도, 계정도, 분석 도구도 없습니다. Ollama는 `127.0.0.1`하고만 이야기하고, 바깥에서 도는 클라우드 모델은 목록에서 뺍니다.

사전을 깊이 읽기 위해 macOS 사전 서비스의 공개되지 않은 함수를 씁니다. 그 함수가 없어지면 공개된 함수로 물러나 뜻만 간단히 보여 줍니다.

## 단축키

| | |
|---|---|
| `←` `→` `Space` | 쪽 넘기기 |
| `⌥⌘←` `⌥⌘→` | 장 넘기기 |
| `⌘O` | 책 가져오기 |
| `⌘F` | 책에서 찾기 |
| `⌘T` `⌘L` | 목차, 하이라이트 |
| `⌘+` `⌘-` | 글자 크기 |

## 코드

```
Sources/PageflowCore   문서 변환, 사전, 마블지 계산
Sources/Pageflow       앱 화면
Sources/IconForge      앱 아이콘을 그리는 작은 프로그램
```

바깥 라이브러리를 쓰지 않습니다. 책과 기록은 `~/Library/Application Support/Pageflow`에 있습니다.

## 만든 사람

**Geonhee** ([@geonhee15](https://github.com/geonhee15))가 **Claude Opus 5.6**과 함께 개발했습니다.

[MIT 라이선스](LICENSE)

---

**English** Pageflow is a native macOS reader that turns your PDF, EPUB, Word, Markdown and text files into books on a shelf, each with its own computed marbled-paper cover. Select a word to see its definition, examples and pronunciation from the macOS dictionaries, or an on-device AI explanation of what it means in that sentence. Built by Geonhee with Claude Opus 5.6. Download the DMG from [Releases](https://github.com/geonhee15/Pageflow/releases/latest) (macOS 15+, universal; not notarized, so allow it once under System Settings → Privacy & Security), or build it with `scripts/build-app.sh`.
