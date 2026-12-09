# 상세 회전 통합 검증 실행기

`tool/rotation_mockup.dart`는 이제 일반 앱과 동일한 `MainScreen` 상세 회전을 실행한다. 임시 미리보기 상태를 별도로 보관하지 않으며 적용·Undo/Redo·저장·분할·병합·압축·이미지 변환이 실제 편집 상태를 사용한다. 기울어진 3페이지 합성 PDF의 2페이지에서 시작한다.

```sh
flutter run -d linux -t tool/rotation_mockup.dart
flutter run -d macos -t tool/rotation_mockup.dart
```

`--dart-define=ROTATION_DEMO_PDF=/absolute/path/sample.pdf`로 다른 PDF를, `--dart-define=ROTATION_THEME=dark`로 다크 테마를 선택한다. 설정은 실행 중 메모리에만 저장한다.

- 일반 앱에서도 90° 버튼 옆 상세 회전으로 진입한다. 하단 도구줄, 기본 숨김 격자, 더보기 메뉴를 유지했다.
- 각도 직접 입력·±0.1°·손잡이 드래그, 현재/범위/전체 적용을 지원한다.
- 자동 맞춤은 선택 범위의 페이지별 기울기를 제안한다. 감지 불확실 페이지는 자동 선택하지 않는다. 여러 페이지 결과에서 제외하거나 해당 페이지로 이동해 직접 조절한다.
- 자동 맞춤을 다시 실행해도 보정이 중복되지 않는다. 적용은 하나의 Undo/Redo 작업이다.
- 내용 잘림 방지를 끄면 원래 캔버스를 유지한다. 켜면 회전한 네 모서리를 포함하도록 캔버스를 늘린다.
- 상세 회전 미리보기는 자동 맞춤 크기를 사용한다. 이 상태에서는 일반 뷰어의 확대 버튼과 상단 편집 작업이 비활성화된다. 적용/취소 후 다시 사용할 수 있다.

`tool/rotation_native_qa.dart`는 macOS 네이티브 호스트에서 감지·PDFium 변환·Undo/Redo·저장·텍스트 유지·압축·암호 보존을 검사하는 별도 QA 진입점이다. `PDFLIBRE_QA_OUTPUT` 환경변수 또는 앱 번들 상위의 `rotation-native-mac` 폴더에 결과를 기록한다. 일반 `lib/main.dart`에는 QA 실행이 포함되지 않는다.

검증 결과와 제한 사항: 프로젝트 `output/integration-20261130/rotation-integration-verification.md`.

## macOS 접근성 검증

macOS 실행기는 일반 앱처럼 네이티브 접근성 활성화 상태를 따른다. Dart의
`ensureSemantics()`를 계속 유지하면 macOS가 접근성 브리지를 새로 만들었을 때
전체 트리 대신 증분 갱신만 전달될 수 있다. Linux의 관측용 핸들은 유지한다.

`tool/rotation_semantics_qa.dart`는 같은 화면을 실행하며 네이티브 활성화 상태와
전달한 노드 갱신을 앱 번들 옆 `rotation-semantics-diagnostics`에 기록한다.
테스트 PDF·UI 노드의 텍스트도 기록하므로 합성 문서 검증에 사용한다.
`--dart-define=ROTATION_FORCE_SEMANTICS=true`는 이전 QA 시작 조건을 재현하는
진단 전용 옵션이다. 정상 검증에는 지정하지 않는다.

2026-12-01 수정·검증 기록: `output/rotation-crash-fix-20261201/report.html`.
