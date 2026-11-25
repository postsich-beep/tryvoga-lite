# 02. Карта джерел інформації для «Відбій»

Дата дослідження: 25 листопада 2026 р. Аналітик джерел консиліуму.
Пов'язані файли: [`db/official_oblast.json`](../db/official_oblast.json), [`db/blacklist.json`](../db/blacklist.json).

## 0. Межі дослідження: прочитати спершу

- Зроблено близько 30 пошуків і близько 40 переглядів сторінок. Далі спільний на всіх агентів
  ліміт пошуку цього ходу (200 запитів) вичерпався. Нові сторінки відкрити було неможливо:
  WebFetch пускає лише адреси з результатів пошуку. Спроба відкрити voladm.gov.ua без пошуку
  заблокована (запит дозволу без відповіді).
- **Не покрито** (потрібен наступний прохід, запити в розділі 9):
  - Telegram-хендли ДСНС (центр і області), Нацполіції (центр і області), Повітряних сил,
    Генштабу, Центру протидії дезінформації;
  - Telegram-хендли редакцій Суспільного, крім Львова;
  - офіційні переліки ворожих каналів (СБУ, ЦПД, ГУР, РНБО, спільна заява на kmu.gov.ua).
    **`blacklist.json` порожній (`[]`)**: жодного офіційного переліку не відкрито;
  - вода, Укрзалізниця, мобільний зв'язок, пункти незламності, data.gov.ua, RSS, Viber- і
    WhatsApp-спільноти міськрад.
- Хендли з пам'яті сюди не вписано: вписано лише те, що видно на сторінках цієї сесії.

## 1. Статус тривог: API та сервіси

| Джерело | Хто веде | Доступ | Що віддає | Умови й легальність | Для «Відбій» |
| --- | --- | --- | --- | --- | --- |
| **API «Повітряна тривога»** `api.ukrainealarm.com` | Ajax Systems, Stfalcon, волонтер Артем Лемешев, за підтримки Мінцифри | Ключ за заявкою: контакти й короткий опис проєкту ([dou.ua, 27.04.2022](https://dou.ua/lenta/news/air-alarm-application-version-3/); [ajax.systems](https://ajax.systems/ua/blog/air-alert-3-0/)). Swagger: `api.ukrainealarm.com/swagger/index.html` ([PyPI ukrainealarm](https://pypi.org/project/ukrainealarm)) | Тривоги по областях, районах, громадах. Типи, як їх читає Home Assistant: Air, Air red/yellow, Artillery, Chemical, Nuclear, Urban Fights, Unknown ([home-assistant.io](https://www.home-assistant.io/integrations/ukraine_alarm/)) | Ліміти й умови в джерелах не опубліковано. Сигнал вручну вмикають чергові обласних центрів оповіщення; доступ дають через ОДА або ДСНС. Застосунок часто випереджає сирену на 1–2 хв ([dou.ua, інтерв'ю 25.04.2022](https://dou.ua/lenta/interviews/air-alarm-application/)) | Основне джерело. Подати заявку на ключ: усуває ризик 5.2.2 App Store |
| **siren.pp.ua** | Павло Аннеков (він же єдиний супровідник клієнта `ukrainealarm` на PyPI) | Без ключа | Документація HA називає його «public wrapper for the Ukraine Alarm web service» | Умов не опубліковано. HA радить стежити не більше ніж за 5 регіонами, опитування раз на 10 с, щоб не впертися в ліміт | Чинне джерело. До магазинів потрібна письмова згода автора або власний ключ |
| **alerts.in.ua** | Волонтерський агрегатор | Токен за [формою](https://tally.so/r/nGYpkO): ім'я, email, галузь, вільний опис. Відповідь до 7 днів, зазвичай за 24 год. Тексти від LLM і заявки в одне речення відхиляють. Мови: українська, польська, англійська | Активні тривоги; історія (`month_ago`, `week_ago`); статус області; детальні статуси до громад ([клієнт PHP](https://packagist.org/packages/fyennyi/alerts-in-ua-php)). Корінь даних — офіційний канал «Повітряна тривога»; з 25.08.2022 також локальні офіційні канали; вибухи й розмінування — з медіа ([Wikipedia](https://en.wikipedia.org/wiki/Alerts.in.ua)) | Ліміти й атрибуція: [`docs/sources.md`](../../tryvoga-lite/docs/sources.md) | Заявку подано 24.11 |
| **Telegram «Повітряна тривога»** [`air_alert_ua`](https://t.me/air_alert_ua) | Ajax Systems | Публічний канал | Лише початок і кінець тривог по областях і громадах ([ajax.systems, 15.03.2022](https://ajax.systems/ua/blog/air-alert-telegram-channel)) | Офіційний | Резервне посилання «перевірити статус» на екрані області |
| **Мапа** `map.ukrainealarm.com` | Ті самі розробники | Сайт | Тривоги, час початку й тривалість | Офіційна | Посилання в «Джерелах» |
| **єТривога** | Wild Pluto Sp. z o.o., волонтери в Польщі | Застосунок; канал [`UkraineAlarmSignal`](https://t.me/UkraineAlarmSignal) | Тривоги, ракетна загроза, обстріли, вибухи; мапа дронів | Не пов'язана з держорганами; сигнали вручну надсилає команда волонтерів із «сотень джерел» ([App Store](https://apps.apple.com/us/app/yetrivoga/id1611921749)). API не знайдено | Не джерело статусу. Хіба як неофіційний канал |
| **NEPTUN** `neptun.in.ua` | Не встановлено | За словами автора HA-інтеграції, «documented public API endpoints» без ключа; автор отримав дозвіл команди NEPTUN і зобов'язався вказувати джерело ([форум HA](https://community.home-assistant.io/t/custom-integration-air-threat-monitor-air-alerts-nearby-threats-and-radar-for-ukraine/1018585)) | Знімок загроз по країні та знімок тривог | Інтеграція показує «загрози поруч» і «радар». Це суперечить правилу 4 [`legal.md`](../../tryvoga-lite/docs/legal.md) | Лише як другий незалежний сигнал «є/немає тривоги», без координат, після дозволу NEPTUN і юриста |
| **«Контур»** `kontur.systems`, бот [`kontur_map_bot`](https://t.me/kontur_map_bot) | OSINT-проєкт | Сайт, бот | Рух шахедів, ракет, КАБів, таймлапс; координати приблизні, з текстів відкритих джерел ([dev.ua, 16.06.2026](https://dev.ua/news/v-ukraini-zapustyly-sait-dlia-monitorynhu-povitrianykh-zahroz-u-realnomu-chasi-z-taimlapsom-i-osint-vizualizatsiieiu-droniv-i-raket-1781554164)) | Рух цілей: ризик за ст. 114-2 | **Не інтегрувати** |
| **Ukraine Siren Alerts** `uasa.io` | Bernard Moerdler, Ізраїль | Сайт, Telegram, SMS, email | Оголошення муніципалітетів; мапа понад 24 000 укриттів ([Wikipedia](https://en.wikipedia.org/wiki/Ukraine_Siren_Alerts)) | Умов не знайдено | Ідея для укриттів, див. 4.3 |
| **Київ Цифровий** | КМДА | Застосунок | Тривоги для Києва; графіки ДТЕК ([zn.ua](https://zn.ua/ukr/UKRAINE/vimknennja-svitla-de-podivitsja-hrafiki-dlja-kozhnoji-oblasti.html)) | Офіційний | Глибоке посилання для Києва (етап «Київ») |

### 1.1. Інцидент 1 листопада 2026 р.: головний урок для архітектури

- Невідомі дістали доступ до інтерфейсу оператора «Повітряної тривоги» й розіслали тривоги,
  яких не було. Хибні тривоги з'явилися в EasyPay і на мапі alerts.in.ua. На Львівщині частина
  вуличних систем увімкнула сигнал «Радіаційна небезпека» ([dev.ua, 02.11.2026](https://dev.ua/en/news/kiberataka-na-povitrianu-tryvohu-1793638032)).
- Мінцифри порадило увімкнути екстрені сповіщення в смартфоні й стежити за офіційними каналами
  Повітряних сил. «Київ Цифровий» інцидент не зачепив.
- Після відновлення (13.11.2026) приблизний рух повітряних цілей у «Повітряній тривозі» видно
  лише після верифікації через Дію, на прохання Повітряних сил ([dev.ua](https://dev.ua/en/news/zastosunok-povitriana-tryvoha-povnistiu-vidnovyv-robotu-1794570784)).
  Звідси: «Відбій» рух цілей не показує і не вбудовує сервіси, які його показують.
- **Висновок.** siren.pp.ua і alerts.in.ua мають один корінь: офіційний API. Два таких джерела
  від хибної тривоги в корені не захищають. Потрібні:
  1. детектор аномалій на сервері: стрибок кількості нових тривог за хвилину, рідкісні типи
     (`Nuclear`, `Chemical`) одразу в багатьох областях. Тоді статус позначається «перевіряється»,
     а користувач отримує посилання на `air_alert_ua` та офіційні канали;
  2. серверний «рубильник», який вимикає пуші без нового релізу;
  3. джерело і час на кожному статусі (уже є в полі `source`).

## 2. Офіційні регіональні комунікації

### 2.1. ОВА та КМВА

Голови й сайти взято з [переліку на kmu.gov.ua](https://www.kmu.gov.ua/diyalnist/regionalna-politika/golovi-oblasnih-ta-kiyivskoyi-miskoyi-derzhadministracij)
(переглянуто 25.11.2026). Telegram — з офіційного переліку каналів ОВА, який у березні 2022 р.
оприлюднили Офіс Президента ([t.me/s/OP_UA](https://t.me/s/OP_UA?before=5817), допис 5798)
і Мінцифри (t.me/mintsyfra/2671, цитує [24tv.ua](https://24tv.ua/ru/dlja-borby-mestnymi-fejkami-opublikovali-oficialnye-telegram_n1885708)).
Той самий перелік повторюють [bukinfo.com.ua](https://bukinfo.com.ua/oblasna-vlada/oficiyni-telegram-kanaly-viyskovyh-administraciy-spysok)
і [сайт Підвисоцької громади](https://pidvysotska-gromada.gov.ua/news/1648123521/).
Новішого переліку в цій сесії не знайдено.

| uid | Регіон | Голова (kmu.gov.ua) | Сайт | Telegram ОВА | Довіра | Примітка |
| --- | --- | --- | --- | --- | --- | --- |
| 3 | Хмельницька | Тюрін С. Г. | adm-km.gov.ua | `khmelnytskaODA` | medium | |
| 4 | Вінницька | Заболотна Н. М. | vin.gov.ua | `vinnytskaODA` | medium | Голову змінено в січні 2026 |
| 5 | Рівненська | Коваль О. С. | rv.gov.ua | — | — | `vitalykoval8` 2022 р. — канал попереднього голови, не додано |
| 8 | Волинська | Романюк Р. В. (т.в.о.) | voladm.gov.ua | `volynskaODA` | medium | |
| 9 | Дніпропетровська | Ганжа О. О. | adm.dp.gov.ua | `dnipropetrovskaODA` | medium | |
| 10 | Житомирська | Бунечко В. І. | oda.zht.gov.ua | `zhytomyrskaODA` | medium | |
| 11 | Закарпатська | Білецький М. З. | carpathia.gov.ua | `zakarpatskaODA` | medium | |
| 12 | Запорізька | Семікін М. О. (т.в.о.) | zoda.gov.ua | — | — | `starukhofficial` 2022 р. — канал колишнього голови, не додано |
| 13 | Івано-Франківська | Онищук С. В. | if.gov.ua | — | — | Офіційним 2022 р. названо канал голови `onyshchuksvitlana`; вона досі голова |
| 14 | Київська | Ткаченко Т. Ф. | koda.gov.ua | `kyivoda` | medium | |
| 15 | Кіровоградська | Райкович А. П. | kr-admin.gov.ua | `kirovohradskaODA` | low | Видно лише в передруку допису Мінреінтеграції (t.me/minre_ua/2193) на [to4ka.fun](https://to4ka.fun/perelik-ofitsijnykh-telehram-kanaliv-ova/) |
| 16 | Луганська | Харченко О. А. | loga.gov.ua | `luhanskaVTSA` | medium | Регіон майже повністю окупований |
| 17 | Миколаївська | Решетілов Г. О. (т.в.о.) | mk.gov.ua | `mykolaivskaODA` | low | Голова змінився після квітня 2026; перевірити, хто веде канал |
| 18 | Одеська | Кіпер О. О. | oda.od.gov.ua | `odeskaODA` | medium | |
| 19 | Полтавська | Дяківнич В. А. | poda.gov.ua | — | — | `DMYTROLUNIN` 2022 р. — канал колишнього голови |
| 20 | Сумська | Григоров О. О. | sm.gov.ua | — | — | `Zhyvytskyy` 2022 р. — канал колишнього голови |
| 21 | Тернопільська | Пастух Т. Т. | oda.te.gov.ua | `ternopilskaODA` | medium | |
| 22 | Харківська | Синєгубов О. В. | kharkivoda.gov.ua | — | — | Офіційним 2022 р. названо канал голови `synegubov`; він досі голова |
| 23 | Херсонська | Прокудін О. С. | khoda.gov.ua | `khersonskaODA` | medium | |
| 24 | Черкаська | Табурець І. І. | ck-oda.gov.ua | `cherkaskaODA` | medium | `AleksandrSkichko` — колишній голова, не додано |
| 25 | Чернігівська | Чаус В. А. | cg.gov.ua | `chernigivskaODA` | medium | |
| 26 | Чернівецька | Осипенко Р. І. | bukoda.gov.ua | `chernivetskaODA` | medium | |
| 27 | Львівська | Козицький М. З. | loda.gov.ua | **`people_of_action`** | **high** | Посилання в шапці й підвалі loda.gov.ua поруч зі сторінкою ОВА у Facebook ([loda.gov.ua](https://loda.gov.ua/news/86188)) |
| 28 | Донецька | Філашкін В. С. | dn.gov.ua | — | — | `pavlokyrylenko_donoda` 2022 р. — канал колишнього голови |
| 29, 30 | АР Крим, Севастополь | — | — | — | — | Окуповані; канали окупаційної влади не додаються ніколи |
| 31 | м. Київ | Ткачов А. С. (в.о. начальника КМВА) | kyivcity.gov.ua | — | — | Telegram КМВА не встановлено; у переліку 2022 р. Києва немає |

Канали голів, що досі на посаді (з переліку 2022 р., довіра medium):
Львів `kozytskyy_maksym_official`, Івано-Франківськ `onyshchuksvitlana`, Харків `synegubov`.

Зміни голів у 2026 р.: подання Кабміну щодо Вінницької, Дніпропетровської, Полтавської та
Чернівецької ОВА ([censor.net, 06.01.2026](https://censor.net/ua/n3594119)); співбесіди щодо
п'яти регіонів, серед них Тернопільська ([liga.net, 04.01.2026](https://news.liga.net/ua/politics/news/zelenskyy-proviv-spivbesidy-z-potentsiynymy-kerivnykamy-ova-piaty-rehioniv)).
У квітні 2026 р. головами Київської, Миколаївської та Запорізької ОВА ще були Калашник, Кім і Федоров
([«Слово і діло», 23.04.2026](https://www.slovoidilo.ua/2026/04/23/infografika/suspilstvo/yaki-avto-ta-neruxomist-zadeklaruvaly-holovy-ova)).
Нині на kmu.gov.ua вказано інших. Висновок: особисті канали голів застарівають швидко,
інституційні (`…ODA`) стабільніші. Перевага — інституційним.

### 2.2. Центральні органи

| Орган | Хендл | Підтвердження |
| --- | --- | --- |
| Офіс Президента | `OP_UA` | Сторінка t.me/s/OP_UA відкрилася в цій сесії |
| Мінцифри | `mintsyfra` | Посилання на допис t.me/mintsyfra/2671 у статті 24tv.ua |
| Мінреінтеграції | `minre_ua` | Посилання на допис t.me/minre_ua/2193 на to4ka.fun |
| Міненерго | `energyofukraine` | [mev.gov.ua](https://www.mev.gov.ua/en/storinka/how-find-information-about-scheduled-and-emergency-power-outages-your-region) |
| ДСНС, Нацполіція, Повітряні сили, Генштаб, ЦПД | **не встановлено** | Ліміт пошуку. Мінцифри 02.11.2026 прямо радить стежити за офіційними каналами Повітряних сил: їх варто додати першими в наступному проході |

### 2.3. Застереження щодо «офіційних» каналів

- Фейкова сторінка голови ЛОВА у Facebook (червень 2023) рекламувала «регіональні» Telegram-канали,
  зокрема «Львів Новини», з емоційними дописами про допомогу й відключення
  ([zaxid.net](https://zaxid.net/nevidomi_stvorili_feykovu_facebook_storinku_golovi_lova_i_zapustili_reklamni_posti_n1565184)).
  Справжня сторінка голови: facebook.com/kozytskyy.maksym.official.
- Укренерго (29.08.2024) попереджало про фейкові «офіційні» сторінки сповіщень про графіки в
  Telegram і фішинг під час «реєстрації» ([УНН](https://unn.ua/en/amp/ukrenergo-warns-about-fake-outage-schedules-in-telegram-channels)).
- Львівська ОВА в жовтні 2024 р. заборонила Telegram на службових пристроях. Офіційних каналів
  держорганів заборона не стосується ([mind.ua](https://mind.ua/news/20280082-lvivska-ova-zaboronila-vikoristannya-telegram-na-sluzhbovih-pristroyah)).
  Ризик на майбутнє: органи можуть скоротити Telegram. Потрібен запасний шлях — сайт ОВА.
- **Правило для бази:** хендл офіційного органу вважати підтвердженим (high), лише якщо на нього
  посилається сайт органу в домені `gov.ua` або офіційний перелік. Див. ідею 7.1.

## 3. Суспільне: регіональні редакції

- **Підтверджено: лише Львів.** Сайт `suspilne.media/lviv/`, Telegram [`suspilnelviv`](https://t.me/suspilnelviv):
  посилання в соцмережах і підвалі сторінки ([suspilne.media/lviv](https://suspilne.media/lviv/1184912-na-lvivsini-10-grudna-budut-diati-grafiki-vidklucenna-elektroenergii/)).
- Для інших 25 регіонів у `official_oblast.json` стоїть адреса за шаблоном `suspilne.media/<редакція>/`
  (kyiv, kharkiv, odesa, dnipro, zaporizhzhia, mykolaiv, kherson, sumy, chernihiv, poltava, cherkasy,
  vinnytsia, zhytomyr, rivne, lutsk, ternopil, khmelnytskyi, chernivtsi, uzhhorod, frankivsk,
  kropyvnytskyi, donbas, crimea) з `confidence: "low"`, `telegram: null`. **Ці адреси в цій сесії
  не перевірено.**
- Як закрити автоматично: сторінка редакції має в підвалі власне посилання t.me, як у Львові.
  Скрипт у GitHub Actions може відкрити 24 сторінки й витягти хендли (ідея 7.1).
- Цінність: зареєстроване медіа, перевірені новини, регіональна прив'язка. Найкращий кандидат на
  «офіційні ЗМІ» в ієрархії «область → місто».

## 4. Інфраструктура

### 4.1. Світло

Офіційного відкритого API графіків не знайдено. Міненерго відсилає до сайтів операторів системи
розподілу (обленерго). Гаряча лінія Міненерго: 0 800 507052.

| Область | Оператор | Графіки (офіційно, [mev.gov.ua](https://mev.gov.ua/en/storinka/where-check-electricity-outage-schedules-and-where-report-violations)) | Кол-центр | Боти й канали |
| --- | --- | --- | --- | --- |
| Вінницька | Вінницяобленерго | voe.com.ua/disconnection/detailed | 0-800-309-595 | Telegram `pat_voe_bot` ([prm.ua](https://prm.ua/en/where-to-view-power-outage-schedules-step-by-step-instructions/)) |
| Волинська | Волиньобленерго | energy.volyn.ua/…/hrafik-vidkliuchen/ | 0-800-210-131 | |
| Дніпропетровська | ДТЕК Дніпровські ЕМ | dtek-dnem.com.ua/ua/shutdowns; static.yasno.ua/dnipro/outages | 0-800-301-497 | Боти у Viber і Telegram без назв ([telegraf](https://news.telegraf.com.ua/ukr/ukraina/2025-10-10/5922635-u-kievi-ta-semi-oblastyakh-diyut-grafiki-vidklyuchennya-svitla-de-ikh-divitisya-posilannya)); також ПЕЕМ «ЦЕК»: cek.dp.ua |
| Донецька | ДТЕК Донецькі ЕМ | dtek-dem.com.ua/ua/shutdowns | 0-800-500-473 | |
| Житомирська | Житомиробленерго | ztoe.com.ua/unhooking-search.php | 0-800-309-282 | |
| Закарпатська | Закарпаттяобленерго | zakarpat.energy/customers/…/schedule/ | 0-800-501-620 | |
| Запорізька | Запоріжжяобленерго | zoe.com.ua | 0-800-304-050 | Telegram `zoetropeUA_bot` (telegraf) |
| м. Київ | ДТЕК Київські ЕМ | dtek-kem.com.ua/ua/shutdowns; static.yasno.ua/kyiv/outages | 0-800-501-588 | Застосунок «Київ Цифровий» |
| Київська | ДТЕК Київські регіональні ЕМ | dtek-krem.com.ua/ua/shutdowns | 0-800-400-740 | |
| Кіровоградська | Кіровоградобленерго | kiroe.com.ua/electricity-blackout | 0-800-501-148 | |
| Львівська | Львівобленерго | poweron.loe.lviv.ua | 0-800-301-568 | Канал `lvivoblenergo`; боти `loeserviceBot` (побут) і `loebiznesbot` (бізнес), також у Viber ([Суспільне Львів](https://suspilne.media/lviv/1184912-na-lvivsini-10-grudna-budut-diati-grafiki-vidklucenna-elektroenergii/); [loda.gov.ua](https://loda.gov.ua/news/79716)) |
| Миколаївська | Миколаївобленерго | off.energy.mk.ua | 0-800-306-001 | Також «Атомсервіс»: info.dpem.mk.ua |
| Одеська | ДТЕК Одеські ЕМ | dtek-oem.com.ua/ua/shutdowns | 0-800-409-090 | |
| Полтавська | Полтаваобленерго | poe.pl.ua/disconnection/… | 0-800-205-035 | Telegram `PltOblEnergo_bot`, Viber без назви (prm.ua) |
| Івано-Франківська | Прикарпаттяобленерго | oe.if.ua/uk/shutdowns_schedules/list | 0-800-504-020 | Viber `oeifuabot` (prm.ua) |
| Рівненська | Рівнеобленерго | roe.vsei.ua/disconnections | 0-362-694-555 | |
| Сумська | Сумиобленерго | soe.com.ua/spozhivacham/vidklyuchennya | 0-800-300-247 | E-Svitlo sm.e-svitlo.com.ua; за форумом HA, у 2026 р. графіки звідти більше не віддаються |
| Тернопільська | Тернопільобленерго | toe.com.ua/news/71 | 0-800-409-040 | |
| Харківська | Харківобленерго | oblenergo.kharkov.ua/uk/gaoinfo | 0-800-508-413 | Чат-бот без назви (telegraf) |
| Херсонська | Херсонобленерго | ksoe.com.ua | 0-552-480-620 | |
| Хмельницька | Хмельницькобленерго | hoe.com.ua/page/informatsija-vidkljuchennja | 0-800-505-062 | |
| Черкаська | Черкасиобленерго | cherkasyoblenergo.com/off | 0-800-501-328 | |
| Чернівецька | Чернівціобленерго | oblenergo.cv.ua/shutdowns/ | 0-372-584-980 | |
| Чернігівська | Чернігівобленерго | chernihivoblenergo.com.ua/blackouts | 0-800-210-310 | Telegram-бот без назви (telegraf) |
| — | ДТЕК (кілька регіонів) | — | — | Канал [`dtek_ua`](https://t.me/dtek_ua) ([zn.ua](https://zn.ua/ukr/UKRAINE/vimknennja-svitla-de-podivitsja-hrafiki-dlja-kozhnoji-oblasti.html)) |

Неофіційні агрегатори й відкритий код:

- **«Промінь»** promin.vlasen.com: мапа 10 міст, черги понад 100 000 будинків у 7 містах; у Львові
  також укриття, вода, опалення, трамваї. Будинки на лініях критичної інфраструктури приховано
  ([dev.ua, 26.10.2026](https://dev.ua/news/promin-1793017021)). API не згадано.
- **miyinvertor.com.ua/map**: мапа всіх обленерго, оновлення щохвилини; дані з YASNO,
  обленерго (через ua-outages) і спільнотних дзеркал ([dev.ua, 11.11.2026](https://dev.ua/news/ukrainets-stvoryv-interaktyvnu-kartu-vidkliuchen-svitla-po-vsii-kraini-1794397958)).
- Інтеграції Home Assistant ([перелік](https://community.home-assistant.io/t/ukrainian-home-assistant-integrations/776849),
  [тема `dtek` на GitHub](https://github.com/topics/dtek)): `ha-yasno-outages` (API Yasno; Київ і
  Дніпро), `ha-lviv-poweroff` (дані EnergyUA для Львівобленерго), `ha-svitlo-yeah`, `ha-energyua`,
  `ha-dtek` та інтеграція з [публічного порталу ДТЕК](https://community.home-assistant.io/t/custom-integration-dtek-ukrainian-power-outages-and-maintenance-for-home-assistant/1027198)
  (Дніпро, Київ, Київщина, Одеса). `chernivtsi-outages` викладав JSON на GitHub, але не оновлюється
  з 22.03.2023 ([ecosyste.ms](https://awesome.ecosyste.ms/projects/github.com%2Fdenysdovhan%2Fchernivtsi-outages)).

**Легальність.** Сторонні проєкти читають сайти й портали обленерго. Умов використання цих сайтів
у сесії не перевірено. Графік аварійних відключень заздалегідь не публікується: в умовах воєнного
стану ця інформація з обмеженим доступом ([kmu.gov.ua, 2022](https://www.kmu.gov.ua/news/grafiki-avarijnogo-vidklyuchennya-elektropostachannya-yak-koli-i-dlya-chogo)).
Тож «Відбій» не повинен показувати чужих прогнозів аварійних відключень.

**Як інтегрувати.** Етап 1 (без ризику): на екрані області й громади кнопки «Графік світла»
(сторінка обленерго з таблиці) і «Бот обленерго». Етап 2: домовленість з автором «Променя» або
miyinvertor чи з обленерго про дані черги за адресою.

### 4.2. Повітря й радіаційний фон

**SaveEcoBot**: якість повітря й радіаційний фон. API з ключем за формою; JSON-адреси станцій і
міст працюють без ключа, але масове збирання — лише за домовленістю; ліцензія CC BY 4.0; посилання
на SaveEcoBot біля кожного показу даних ([saveecobot.com](https://www.saveecobot.com/en/static/api)).
Цінність: після ударів і пожеж (дим), під час тривог типу `Nuclear` і `Chemical`.

### 4.3. Укриття

- «Повітряна тривога» показує розташування укриттів без авторизації ([dev.ua, 13.11.2026](https://dev.ua/en/news/zastosunok-povitriana-tryvoha-povnistiu-vidnovyv-robotu-1794570784)).
- uasa.io: мапа понад 24 000 укриттів; «Промінь» (Львів).
- data.gov.ua і міські портали укриттів не перевірено.
- Звіт ХОВА за 2025 р. згадує укриття й пункти незламності, підключені до інтернету, без кількості
  ([kharkivoda.gov.ua](https://kharkivoda.gov.ua/content/documents/1345/134411/Attaches/zvit_hoda_2025_1_.pdf)).

### 4.4. Вода, транспорт, зв'язок, пункти незламності

Не досліджено (ліміт пошуку). Відоме з побіжних джерел: у Львові «Промінь» показує повідомлення про
воду й опалення та рух трамваїв і тролейбусів.

## 5. Інші канали отримання інформації

- **Telegram.** Дозволені шляхи вже описано в [`legal.md`](../../tryvoga-lite/docs/legal.md): вебперегляд
  на пристрої, віджет допису, Bot API лише там, де бот — адміністратор. Сторінки `t.me/s/<канал>`
  відкриваються й читаються (перевірено на OP_UA).
- **WhatsApp.** Харківська ОВА у 2025 р. публікувала й у WhatsApp (36 дописів), на YouTube
  (22 відео), у Facebook (2434 дописи) і Telegram (2466 дописів) (звіт ХОВА). Отже, в ОВА бувають
  WhatsApp-канали; адрес не встановлено.
- **Facebook / YouTube.** Львівська ОВА: facebook.com/LvivskaODA, канал YouTube у підвалі сайту.
- **RSS, Google News, Viber-спільноти міськрад**: не перевірено. Чи віддають сайти `gov.ua` та
  `suspilne.media` RSS-стрічки, варто перевірити тим самим скриптом.

## 6. Перелік пов'язаних з рф каналів: не виконано

`blacklist.json` = `[]`. Не відкрито жодного офіційного переліку: ні спільної заяви на kmu.gov.ua
(«Спільна заява щодо захисту інформаційного простору України від російських ворожих
Телеграм-каналів»), ні заяв СБУ, ЦПД, ГУР, ні санкцій РНБО. Хендлів з пам'яті не вписую.
Поки перелік не складено, кожен новий неофіційний канал треба вручну перевіряти на
проросійський контент.

## 7. Де ще брати інформацію: нестандартні ідеї

1. **Автоперевірка офіційних хендлів через сайти `gov.ua`: закриваюча задача для бази «офіційне».**
   GitHub Action бере 25 сайтів ОВА з `official_oblast.json` (поле `url`) і сторінки
   `suspilne.media/<редакція>/`, витягає посилання t.me із шапки й підвалу і порівнює з базою.
   На Львові обидва шляхи вже спрацювали (`loda.gov.ua` → `people_of_action`;
   `suspilne.media/lviv` → `suspilnelviv`). Так одним запуском закриваються ОВА, Суспільне,
   а згодом і міськради (`*.gov.ua` громад), без ручного пошуку й без вигаданих хендлів.
2. **Детектор хибних тривог: закриваюча задача для довіри** (розділ 1.1). Після 1 листопада 2026 р.
   це перевага, якої немає в простих агрегаторів.
3. **Картки за типом загрози: унікальна можливість.** Тривога `Nuclear` або `Chemical` показує
   радіаційний фон і якість повітря SaveEcoBot (з атрибуцією) та посилання на офіційні інструкції.
   Тривога `Air` — найближчі укриття.
4. **«Світло» поруч зі статусом громади.** Під час тривоги з відключенням людині важливо, чи
   працюють ліфт і насоси води. Етап 1 — глибокі посилання на обленерго й бота (таблиця 4.1).
5. **Нагадування увімкнути системні екстрені сповіщення: унікальна можливість.** Мінцифри радить
   це після кібератаки. Застосунок не замінює системного каналу, а допомагає його не вимкнути.
   Це узгоджується із застереженням у `legal.md`.
6. **Маркування «офіційне / неофіційне»** і коротке попередження про фейкові «офіційні» канали
   (випадки ЛОВА 2023 і Укренерго 2024).
7. **Запасний шлях без Telegram.** Для кожного офіційного органу зберігати сайт (вже є в базі),
   Facebook і WhatsApp. Якщо Telegram обмежать (законопроєкт № 11115, заборона на службових
   пристроях), застосунок відкриває сайт ОВА.
8. **Спільнота Home Assistant і GitHub як розвідка джерел.** Там першими з'являються робочі
   публічні джерела (Yasno, EnergyUA, портал ДТЕК, NEPTUN). Кожне брати лише після перевірки
   умов або письмового дозволу, як це зробив автор інтеграції NEPTUN.
9. **Практика «Променя»**: приховувати об'єкти на лініях критичної інфраструктури. Те саме
   правило — для будь-яких адресних даних у «Відбій».

## 8. Що не інтегрувати

- «Контур», координати NEPTUN, будь-які карти руху цілей (правило 4, ст. 114-2 КК).
- єТривогу як джерело статусу: сигнали вручну ставлять волонтери.
- Прогнози аварійних відключень.
- Особисті канали колишніх голів ОВА з переліку 2022 р.: `vitalykoval8`, `starukhofficial`,
  `DMYTROLUNIN`, `Zhyvytskyy`, `pavlokyrylenko_donoda`, `chornamary`, `AleksandrSkichko`.

## 9. Наступний прохід: запити

1. `Повітряні сили ЗСУ офіційний телеграм kpszsu`; `Генштаб ЗСУ телеграм офіційний`;
   `Центр протидії дезінформації телеграм`.
2. `ДСНС офіційний телеграм-канал`; для кожної області: `ГУ ДСНС у <область> телеграм`.
3. `Національна поліція телеграм-канал офіційний`; для кожної області: `ГУНП в <область> телеграм`.
4. `Суспільне <місто> телеграм` для 23 редакцій; підтвердити шаблон адрес.
5. `<область> ОВА телеграм` для Рівненської, Запорізької, Полтавської, Сумської, Донецької,
   Харківської, Івано-Франківської ОВА та КМВА; брати результати з доменів `gov.ua`.
6. `Спільна заява щодо захисту інформаційного простору України від російських ворожих
   Телеграм-каналів kmu.gov.ua`; `СБУ перелік телеграм-каналів агентура рф`;
   `ЦПД ворожі телеграм-канали перелік`.
7. `data.gov.ua укриття набір даних`; `Укрзалізниця телеграм офіційний`; `пункти незламності мапа`.

## Джерела, переглянуті в цій сесії

kmu.gov.ua (голови ОДА/ОВА); t.me/s/OP_UA; bukinfo.com.ua; pidvysotska-gromada.gov.ua; to4ka.fun;
24tv.ua; slovoidilo.ua; censor.net; news.liga.net; loda.gov.ua (новини 79716, 86188); mind.ua;
zaxid.net; suspilne.media/lviv; ajax.systems (2 статті); dou.ua (2 статті); en.wikipedia.org
(Alerts.in.ua, Ukraine Siren Alerts); tally.so/r/nGYpkO; home-assistant.io; pypi.org/project/ukrainealarm;
packagist.org (alerts-in-ua-php); docs.rs (ralertsinua-http); apps.apple.com (єТривога);
community.home-assistant.io (3 теми); github.com/topics/dtek; awesome.ecosyste.ms (chernivtsi-outages);
mev.gov.ua (3 сторінки); zn.ua; prm.ua; fakty.com.ua; news.telegraf.com.ua; unn.ua; kmu.gov.ua (2022);
saveecobot.com; dev.ua (5 статей); kharkivoda.gov.ua (звіт 2025).
