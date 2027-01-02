# Translating Miri

Miri shows its interface in the Mac's language when a translation exists, and in English otherwise ([#350](https://github.com/samanyudas/miri/issues/350)).
This file says how to draft and review a translation, and holds the glossary for each language.
Xcode 27 reads it as context when it drafts a translation.

## Where the text lives

Every interface text is in one string catalog, [Localization/Localizable.xcstrings](Localization/Localizable.xcstrings).
Each key is the English text as it stands in the Swift code, so a change to the English text makes a new key that has no translation yet.
`make strings-update` adds new keys and removes keys that the code no longer uses.
`make strings`, which `make native` and CI run, fails when a key lacks a translation in any of the languages below.
The list of languages lives in `LANGUAGES` in [scripts/check-strings.py](scripts/check-strings.py).

| Code | Language | Code | Language |
| --- | --- | --- | --- |
| `en` | English | `it` | Italian |
| `zh-Hans` | Simplified Chinese | `ru` | Russian |
| `zh-Hant` | Traditional Chinese | `ar` | Arabic |
| `es` | Spanish | `hi` | Hindi |
| `fr` | French | `nl` | Dutch |
| `de` | German | `tr` | Turkish |
| `ja` | Japanese | `pl` | Polish |
| `ko` | Korean | `id` | Indonesian |
| `pt-BR` | Brazilian Portuguese | `vi` | Vietnamese |
| `pt-PT` | European Portuguese | `th` | Thai |
| `uk` | Ukrainian | `sv` | Swedish |

## Add or change interface text

A change that adds or edits interface text also adds its translation in every language above.

1. Change the English text in the Swift code.
2. Run `make strings-update`.
3. Draft the translation of each new key, in every language, with the rules below.
   An AI model may draft it.
   Mark each draft `needs_review`, as Xcode's **Mark as Needs Review** does.
4. Have a second model, or a person who reads the language, check the draft against the glossary.
5. Run `make strings`.

### Add a text that the engine shows

The engine draws the texts of the window overview, and looks up their translations in the same catalog.
`make strings-update` cannot see these texts, because no Swift code holds them.

1. Use a key that the catalog has already, if it means the same in every language.
2. Otherwise add the key to the catalog by hand, with `"extractionState": "manual"`, which makes `make strings-update` keep it.
   Add a `comment` that says where the user sees the text.
3. Draft and check the translations as above.

`make compat` fails when the engine shows a text that the catalog lacks.

A native speaker who reviews a translation marks it `translated`.
A draft that no native speaker has reviewed yet still ships, and does not fail `make strings`.

## Rules for every language

- Keep every placeholder, such as `%@`, `%lld`, or `%d`, with the same type and count as the English text.
  When the words change order, number them, such as `%1$@` and `%2$@`.
- Keep a space at the start or end of the text.
  Some texts, such as `Note: ` and `Keypad `, are joined to other text in the code.
- Keep these as they are: the name Miri, the shortcut symbols ⌃ ⌥ ⇧ ⌘, and code words such as `miri.strip_gesture`, `options.stack_limit`, `"off"`, `"left"`, `bindings`, `TOML`, `UTF-8`, `ctrl`, `alt`, `cmd`, `leftarrow`, and `fn`.
  The Diagnostics Report also keeps its Markdown marks, such as `## `, `### `, and `- `.
- Name a macOS setting, shortcut, or menu command exactly as macOS shows it in that language.
  Match macOS's own System Settings localization and existing entries in `Localization/Localizable.xcstrings`.
  A path such as `System Settings > Desktop & Dock > Windows` keeps its ` > ` marks between the translated names.
- Keep left, right, above, and below as the screen's real directions, also in Arabic.
  "Focus column left" moves focus to the left on the screen in every language.
- Keep the ellipsis `…` where the English text has it.
  It marks a command that opens a window or asks a question first.
- Use the quotation marks of the language, such as « » in French or „ “ in German.
- Use the register and words that macOS itself uses in that language, such as _du_ in German and _vous_ in French.
- Keep the text about as short as the English text where the language allows.
  Settings wraps long text, but a short label reads faster.
- Never use the em dash.

## Glossary

The Miri terms below are the words each translation uses for Miri's own concepts.
For macOS System Settings names, follow macOS's own localization and existing entries in `Localization/Localizable.xcstrings`.
[GLOSSARY.md](GLOSSARY.md) defines the English terms.

| English | Meaning |
| --- | --- |
| Miri | The app's name. Never translate it. |
| engine | The program inside Miri that arranges windows. |
| strip | The row of columns on one display and Space, which scrolls left and right. |
| column | One place in a strip. It holds one window, or a stack of windows. |
| stack | Two or more windows on top of each other in one column. |
| display | A physical screen. Use the word that macOS uses for Displays in System Settings. |
| Space | A macOS desktop from Mission Control. Use the word that macOS uses for it. |
| desktop | One of the numbered strips that Miri keeps in one Space. Use the word that macOS uses for Desktop in Mission Control. |
| focus | The window that takes the keyboard. "Focus column left" moves focus, not a window. |
| float | A window that floats sits above the strip, outside its columns. |
| strip swipe | The trackpad swipe that scrolls the strip. |
| shortcut | A keyboard shortcut. Use the word that macOS uses in Keyboard Shortcuts. |
| window management | What Miri does while it runs: arranging windows. |
| configuration file | The file `config.toml` that holds Miri's settings and shortcuts. |
| Window Rules | Settings page and per-app or per-window rules for placement, focus, display, and initial width. |
| License | Settings page and activation state for Miri's Kelviq license. |
| Miri Dock | Miri's optional floating strip HUD showing columns, stacks, and off-screen windows. |
| Window overview | Zoomed-out row of window cards and floating shelf across each display. |
| Find a Window | Floating fuzzy-search picker for jumping to any open or minimized window. |
| Shortcut cheat sheet | On-demand HUD listing Miri's active keyboard shortcuts. |

## Glossary by language

Each table lists Miri's own terms and Settings page names in that language.

### Simplified Chinese (`zh-Hans`)

| English | Simplified Chinese |
| --- | --- |
| engine | 引擎 |
| strip | 条带 |
| column | 列 |
| stack | 堆叠 |
| display | 显示器 |
| Space | 空间 |
| focus | 焦点 |
| float | 浮动 |
| strip swipe | 条带轻扫 |
| gesture test | 手势测试 |
| shortcut | 快捷键 |
| window management | 窗口管理 |
| configuration file | 配置文件 |
| preset widths | 预设宽度 |
| Setup | 准备工作 |
| General | 通用 |
| Layout | 布局 |
| Shortcuts | 快捷键 |
| Gestures | 手势 |
| Diagnostics | 诊断 |
| Window Rules | 窗口规则 |
| License | 许可证 |
| Miri Dock | Miri 程序坞 |
| Window overview | 窗口概览 |
| Find a Window | 查找窗口 |
| Shortcut cheat sheet | 快捷键速查表 |

### Traditional Chinese (`zh-Hant`)

| English | Traditional Chinese |
| --- | --- |
| engine | 引擎 |
| strip | 條帶 |
| column | 欄 |
| stack | 堆疊 |
| display | 顯示器 |
| Space | 空間 |
| focus | 焦點 |
| float | 浮動 |
| strip swipe | 條帶滑動 |
| gesture test | 手勢測試 |
| shortcut | 快速鍵 |
| window management | 視窗管理 |
| configuration file | 設定檔 |
| preset widths | 預設寬度 |
| Setup | 準備工作 |
| General | 一般 |
| Layout | 佈局 |
| Shortcuts | 快速鍵 |
| Gestures | 手勢 |
| Diagnostics | 診斷 |
| Window Rules | 視窗規則 |
| License | 授權 |
| Miri Dock | Miri Dock |
| Window overview | 視窗概覽 |
| Find a Window | 尋找視窗 |
| Shortcut cheat sheet | 快速鍵速查表 |

### Spanish (`es`)

| English | Spanish |
| --- | --- |
| engine | motor |
| strip | tira |
| column | columna |
| stack | pila |
| display | pantalla |
| Space | Space |
| focus | activar (ventana, columna o pantalla activa) |
| float | flotante |
| strip swipe | deslizamiento de la tira |
| gesture test | prueba del gesto |
| shortcut | atajo |
| window management | gestión de ventanas |
| configuration file | archivo de configuración |
| preset widths | anchos predefinidos |
| Setup | Configuración |
| General | General |
| Layout | Disposición |
| Shortcuts | Atajos |
| Gestures | Gestos |
| Diagnostics | Diagnóstico |
| Window Rules | Reglas de ventanas |
| License | Licencia |
| Miri Dock | Dock de Miri |
| Window overview | Vista general de ventanas |
| Find a Window | Buscar una ventana |
| Shortcut cheat sheet | Guía de atajos |

### French (`fr`)

| English | French |
| --- | --- |
| engine | moteur |
| strip | bande |
| column | colonne |
| stack | pile |
| display | moniteur |
| Space | Space |
| focus | activer (fenêtre, colonne ou moniteur actif) |
| float | flottante |
| strip swipe | balayage de bande |
| gesture test | test du geste |
| shortcut | raccourci |
| window management | gestion des fenêtres |
| configuration file | fichier de configuration |
| preset widths | largeurs prédéfinies |
| Setup | Configuration |
| General | Général |
| Layout | Disposition |
| Shortcuts | Raccourcis |
| Gestures | Gestes |
| Diagnostics | Diagnostic |
| Window Rules | Règles de fenêtre |
| License | Licence |
| Miri Dock | Dock Miri |
| Window overview | Vue d’ensemble des fenêtres |
| Find a Window | Rechercher une fenêtre |
| Shortcut cheat sheet | Aide-mémoire des raccourcis |

### German (`de`)

| English | German |
| --- | --- |
| engine | Engine |
| strip | Streifen |
| column | Spalte |
| stack | Stapel |
| display | Display |
| Space | Space |
| focus | Fokus |
| float | schweben |
| strip swipe | Streifengeste |
| gesture test | Gestentest |
| shortcut | Kurzbefehl |
| window management | Fensterverwaltung |
| configuration file | Konfigurationsdatei |
| preset widths | Breitenvorgaben |
| Setup | Einrichtung |
| General | Allgemein |
| Layout | Layout |
| Shortcuts | Kurzbefehle |
| Gestures | Gesten |
| Diagnostics | Diagnose |
| Window Rules | Fensterregeln |
| License | Lizenz |
| Miri Dock | Miri-Dock |
| Window overview | Fensterübersicht |
| Find a Window | Fenster suchen |
| Shortcut cheat sheet | Kurzbefehl-Übersicht |

### Japanese (`ja`)

| English | Japanese |
| --- | --- |
| engine | エンジン |
| strip | ストリップ |
| column | 列 |
| stack | スタック |
| display | ディスプレイ |
| Space | 操作スペース |
| focus | フォーカス |
| float | フロート |
| strip swipe | ストリップのスワイプ |
| gesture test | ジェスチャテスト |
| shortcut | ショートカット |
| window management | ウインドウ管理 |
| configuration file | 設定ファイル |
| preset widths | プリセット幅 |
| Setup | セットアップ |
| General | 一般 |
| Layout | レイアウト |
| Shortcuts | ショートカット |
| Gestures | ジェスチャ |
| Diagnostics | 診断 |
| Window Rules | ウインドウルール |
| License | ライセンス |
| Miri Dock | Miri ドック |
| Window overview | ウインドウ一覧 |
| Find a Window | ウインドウを探す |
| Shortcut cheat sheet | ショートカットチートシート |

### Korean (`ko`)

| English | Korean |
| --- | --- |
| engine | 엔진 |
| strip | 스트립 |
| column | 열 |
| stack | 스택 |
| display | 디스플레이 |
| Space | Space |
| focus | 초점 |
| float | 띄우기 |
| strip swipe | 스트립 쓸어넘기기 |
| gesture test | 제스처 테스트 |
| shortcut | 단축키 |
| window management | 윈도우 관리 |
| configuration file | 구성 파일 |
| preset widths | 사전 설정 너비 |
| Setup | 준비 |
| General | 일반 |
| Layout | 레이아웃 |
| Shortcuts | 단축키 |
| Gestures | 제스처 |
| Diagnostics | 진단 |
| Window Rules | 윈도우 규칙 |
| License | 라이선스 |
| Miri Dock | Miri Dock |
| Window overview | 윈도우 개요 |
| Find a Window | 윈도우 찾기 |
| Shortcut cheat sheet | 단축키 요약표 |

### Brazilian Portuguese (`pt-BR`)

| English | Brazilian Portuguese |
| --- | --- |
| engine | motor |
| strip | faixa |
| column | coluna |
| stack | pilha |
| display | tela |
| Space | Space |
| focus | foco (focar; janela em foco) |
| float | flutuar (flutuação) |
| strip swipe | gesto da faixa |
| gesture test | teste do gesto |
| shortcut | atalho |
| window management | gerenciamento de janelas |
| configuration file | arquivo de configuração |
| preset widths | larguras predefinidas |
| Setup | Configuração |
| General | Geral |
| Layout | Layout |
| Shortcuts | Atalhos |
| Gestures | Gestos |
| Diagnostics | Diagnóstico |
| Window Rules | Regras de Janela |
| License | Licença |
| Miri Dock | Dock do Miri |
| Window overview | Visão geral das janelas |
| Find a Window | Buscar uma janela |
| Shortcut cheat sheet | Guia de atalhos |

### European Portuguese (`pt-PT`)

| English | European Portuguese |
| --- | --- |
| engine | motor |
| strip | faixa |
| column | coluna |
| stack | pilha |
| display | monitor |
| Space | Space |
| focus | foco (focar; janela em foco) |
| float | flutuar (flutuação) |
| strip swipe | gesto da faixa |
| gesture test | teste do gesto |
| shortcut | atalho |
| window management | gestão de janelas |
| configuration file | ficheiro de configuração |
| preset widths | larguras predefinidas |
| Setup | Configuração |
| General | Geral |
| Layout | Disposição |
| Shortcuts | Atalhos |
| Gestures | Gestos |
| Diagnostics | Diagnóstico |
| Window Rules | Regras de janela |
| License | Licença |
| Miri Dock | Dock do Miri |
| Window overview | Vista geral das janelas |
| Find a Window | Procurar uma janela |
| Shortcut cheat sheet | Guia de atalhos |

### Italian (`it`)

| English | Italian |
| --- | --- |
| engine | motore |
| strip | striscia |
| column | colonna |
| stack | pila |
| display | schermo |
| Space | spazio |
| focus | attivare (finestra, colonna o schermo attivo) |
| float | fluttuante |
| strip swipe | scorrimento della striscia |
| gesture test | test del gesto |
| shortcut | scorciatoia |
| window management | gestione delle finestre |
| configuration file | file di configurazione |
| preset widths | larghezze predefinite |
| Setup | Configurazione |
| General | Generali |
| Layout | Disposizione |
| Shortcuts | Scorciatoie |
| Gestures | Gesti |
| Diagnostics | Diagnostica |
| Window Rules | Regole finestre |
| License | Licenza |
| Miri Dock | Dock di Miri |
| Window overview | Panoramica delle finestre |
| Find a Window | Cerca una finestra |
| Shortcut cheat sheet | Guida alle scorciatoie |

### Russian (`ru`)

| English | Russian |
| --- | --- |
| engine | движок |
| strip | лента |
| column | колонка |
| stack | стопка |
| display | дисплей |
| Space | пространство |
| focus | фокус |
| float | плавающее окно |
| strip swipe | смахивание по ленте |
| gesture test | проверка жеста |
| shortcut | сочетание клавиш |
| window management | управление окнами |
| configuration file | файл конфигурации |
| preset widths | заданные ширины |
| Setup | Подготовка |
| General | Основные |
| Layout | Расположение |
| Shortcuts | Сочетания клавиш |
| Gestures | Жесты |
| Diagnostics | Диагностика |
| Window Rules | Правила окон |
| License | Лицензия |
| Miri Dock | Док Miri |
| Window overview | Обзор окон |
| Find a Window | Найти окно |
| Shortcut cheat sheet | Шпаргалка сочетаний клавиш |

### Arabic (`ar`)

| English | Arabic |
| --- | --- |
| engine | المحرك |
| strip | الشريط |
| column | العمود |
| stack | الرزمة |
| display | شاشة العرض |
| Space | مساحة |
| focus | التركيز |
| float | تعويم (نافذة عائمة) |
| strip swipe | التمرير السريع للشريط |
| gesture test | اختبار الإيماءة |
| shortcut | اختصار |
| window management | إدارة النوافذ |
| configuration file | ملف التكوين |
| preset widths | العروض المعدة مسبقًا |
| Setup | الإعداد |
| General | عام |
| Layout | التخطيط |
| Shortcuts | الاختصارات |
| Gestures | الإيماءات |
| Diagnostics | التشخيص |
| Window Rules | قواعد النوافذ |
| License | الترخيص |
| Miri Dock | شريط Miri |
| Window overview | النظرة العامة على النوافذ |
| Find a Window | العثور على نافذة |
| Shortcut cheat sheet | دليل الاختصارات |

### Hindi (`hi`)

| English | Hindi |
| --- | --- |
| engine | इंजन |
| strip | स्ट्रिप |
| column | कॉलम |
| stack | स्टैक |
| display | डिस्प्ले |
| Space | Space |
| focus | फ़ोकस |
| float | फ़्लोट |
| strip swipe | स्ट्रिप स्वाइप |
| gesture test | जेस्चर टेस्ट |
| shortcut | शॉर्टकट |
| window management | विंडो प्रबंधन |
| configuration file | कॉन्फ़िगरेशन फ़ाइल |
| preset widths | प्रीसेट चौड़ाइयाँ |
| Setup | सेटअप |
| General | सामान्य |
| Layout | लेआउट |
| Shortcuts | शॉर्टकट |
| Gestures | जेस्चर |
| Diagnostics | डायग्नॉस्टिक्स |
| Window Rules | विंडो नियम |
| License | लाइसेंस |
| Miri Dock | Miri डॉक |
| Window overview | विंडो ओवरव्यू |
| Find a Window | विंडो ढूँढें |
| Shortcut cheat sheet | शॉर्टकट सूची |

### Dutch (`nl`)

| English | Dutch |
| --- | --- |
| engine | engine |
| strip | strook |
| column | kolom |
| stack | stapel |
| display | beeldscherm |
| Space | space |
| focus | focus |
| float | zweven |
| strip swipe | strookgebaar |
| gesture test | gebarentest |
| shortcut | toetscombinatie |
| window management | vensterbeheer |
| configuration file | configuratiebestand |
| preset widths | breedtevoorinstellingen |
| Setup | Configuratie |
| General | Algemeen |
| Layout | Indeling |
| Shortcuts | Toetscombinaties |
| Gestures | Gebaren |
| Diagnostics | Diagnose |
| Window Rules | Vensterregels |
| License | Licentie |
| Miri Dock | Miri-dock |
| Window overview | Vensteroverzicht |
| Find a Window | Zoek een venster |
| Shortcut cheat sheet | Toetscombinatie-overzicht |

### Turkish (`tr`)

| English | Turkish |
| --- | --- |
| engine | motor |
| strip | şerit |
| column | sütun |
| stack | yığın |
| display | ekran |
| Space | Spaces alanı |
| focus | odak |
| float | yüzdürmek (yüzen pencere) |
| strip swipe | şerit kaydırma |
| gesture test | hareket testi |
| shortcut | kestirme |
| window management | pencere yönetimi |
| configuration file | yapılandırma dosyası |
| preset widths | hazır genişlikler |
| Setup | Kurulum |
| General | Genel |
| Layout | Yerleşim |
| Shortcuts | Kestirmeler |
| Gestures | Hareketler |
| Diagnostics | Tanılama |
| Window Rules | Pencere Kuralları |
| License | Lisans |
| Miri Dock | Miri Dock |
| Window overview | Pencere genel bakışı |
| Find a Window | Pencere bul |
| Shortcut cheat sheet | Kestirme özeti |

### Polish (`pl`)

| English | Polish |
| --- | --- |
| engine | silnik |
| strip | pas |
| column | kolumna |
| stack | stos |
| display | wyświetlacz |
| Space | przestrzeń |
| focus | aktywne okno |
| float | okno pływające |
| strip swipe | przesuwanie pasa |
| gesture test | test gestu |
| shortcut | skrót |
| window management | zarządzanie oknami |
| configuration file | plik konfiguracji |
| preset widths | predefiniowane szerokości |
| Setup | Przygotowanie |
| General | Ogólne |
| Layout | Układ |
| Shortcuts | Skróty |
| Gestures | Gesty |
| Diagnostics | Diagnostyka |
| Window Rules | Reguły okien |
| License | Licencja |
| Miri Dock | Dock Miri |
| Window overview | Przegląd okien |
| Find a Window | Znajdź okno |
| Shortcut cheat sheet | Ściągawka skrótów |

### Indonesian (`id`)

| English | Indonesian |
| --- | --- |
| engine | mesin |
| strip | lajur |
| column | kolom |
| stack | tumpukan |
| display | layar |
| Space | Space |
| focus | fokus (jendela terfokus) |
| float | mengambang |
| strip swipe | gesek lajur |
| gesture test | tes gerakan |
| shortcut | pintasan |
| window management | pengelolaan jendela |
| configuration file | file konfigurasi |
| preset widths | lebar prasetel |
| Setup | Penyiapan |
| General | Umum |
| Layout | Tata Letak |
| Shortcuts | Pintasan |
| Gestures | Gerakan |
| Diagnostics | Diagnostik |
| Window Rules | Aturan Jendela |
| License | Lisensi |
| Miri Dock | Miri Dock |
| Window overview | Ikhtisar jendela |
| Find a Window | Cari jendela |
| Shortcut cheat sheet | Panduan pintasan |

### Vietnamese (`vi`)

| English | Vietnamese |
| --- | --- |
| engine | bộ máy |
| strip | dải |
| column | cột |
| stack | chồng |
| display | màn hình |
| Space | Space |
| focus | tiêu điểm |
| float | thả nổi |
| strip swipe | vuốt dải |
| gesture test | kiểm tra cử chỉ |
| shortcut | phím tắt |
| window management | quản lý cửa sổ |
| configuration file | tệp cấu hình |
| preset widths | độ rộng đặt sẵn |
| Setup | Thiết lập |
| General | Cài đặt chung |
| Layout | Bố cục |
| Shortcuts | Phím tắt |
| Gestures | Cử chỉ |
| Diagnostics | Chẩn đoán |
| Window Rules | Quy tắc cửa sổ |
| License | Giấy phép |
| Miri Dock | Miri Dock |
| Window overview | Tổng quan cửa sổ |
| Find a Window | Tìm cửa sổ |
| Shortcut cheat sheet | Bảng phím tắt |

### Thai (`th`)

| English | Thai |
| --- | --- |
| engine | เอนจิน |
| strip | แถว |
| column | คอลัมน์ |
| stack | กองซ้อน |
| display | จอภาพ |
| Space | Space |
| focus | โฟกัส |
| float | ลอย |
| strip swipe | การปัดแถว |
| gesture test | การทดสอบคำสั่งนิ้ว |
| shortcut | ปุ่มลัด |
| window management | การจัดการหน้าต่าง |
| configuration file | ไฟล์การกำหนดค่า |
| preset widths | ความกว้างที่ตั้งไว้ |
| Setup | เตรียมพร้อม |
| General | ทั่วไป |
| Layout | เค้าโครง |
| Shortcuts | ปุ่มลัด |
| Gestures | คำสั่งนิ้ว |
| Diagnostics | การวินิจฉัย |
| Window Rules | กฎหน้าต่าง |
| License | สิทธิ์การใช้งาน |
| Miri Dock | Miri Dock |
| Window overview | ภาพรวมหน้าต่าง |
| Find a Window | ค้นหาหน้าต่าง |
| Shortcut cheat sheet | แผ่นสรุปปุ่มลัด |

### Ukrainian (`uk`)

| English | Ukrainian |
| --- | --- |
| engine | рушій |
| strip | стрічка |
| column | колонка |
| stack | стос |
| display | дисплей |
| Space | простір |
| focus | фокус |
| float | плаваюче вікно |
| strip swipe | змахування стрічки |
| gesture test | перевірка жесту |
| shortcut | скорочення |
| window management | керування вікнами |
| configuration file | файл конфігурації |
| preset widths | задані ширини |
| Setup | Підготовка |
| General | Загальні |
| Layout | Розташування |
| Shortcuts | Скорочення |
| Gestures | Жести |
| Diagnostics | Діагностика |
| Window Rules | Правила вікон |
| License | Ліцензія |
| Miri Dock | Док Miri |
| Window overview | Огляд вікон |
| Find a Window | Знайти вікно |
| Shortcut cheat sheet | Шпаргалка скорочень |

### Swedish (`sv`)

| English | Swedish |
| --- | --- |
| engine | motor |
| strip | remsa |
| column | kolumn |
| stack | stapel |
| display | bildskärm |
| Space | Space |
| focus | fokus |
| float | flyta |
| strip swipe | remsvep |
| gesture test | gesttest |
| shortcut | kortkommando |
| window management | fönsterhantering |
| configuration file | konfigurationsfil |
| preset widths | förinställda bredder |
| Setup | Konfiguration |
| General | Allmänt |
| Layout | Layout |
| Shortcuts | Kortkommandon |
| Gestures | Gester |
| Diagnostics | Diagnostik |
| Window Rules | Fönsterregler |
| License | Licens |
| Miri Dock | Miri-docka |
| Window overview | Fönsteröversikt |
| Find a Window | Sök efter ett fönster |
| Shortcut cheat sheet | Översikt för kortkommandon |
