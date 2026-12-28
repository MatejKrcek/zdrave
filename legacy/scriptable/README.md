# Fitbit → iOS widgety (Scriptable + Google Health API v4)

Sada iOS widgetů, které berou data z Fitbitu přes **Google Health API v4** a kreslí je
na plochu iPhonu pomocí appky [Scriptable](https://scriptable.app). Žádný server, žádný
build — každý widget je jeden samostatný `.js` soubor, který si Scriptable pustí sám
na telefonu.

Součástí je i lokální runner (`run-local.mjs`), takže widget jde vyvíjet a renderovat
na Macu v prohlížeči a nemusíš po každé změně sahat po telefonu.

> **Kredence tady nejsou.** Všude, kde má být Client ID / Secret / Refresh token, je
> placeholder. Každý si musí udělat vlastní — token je vázaný na tvůj Google účet
> a tvoje data. Postup je v kapitole [Setup od nuly](#setup-od-nuly).

---

## Obsah

- [Jak to funguje](#jak-to-funguje)
- [Widgety](#widgety)
  - [widget-readiness.js — Readiness + spánek](#widget-readinessjs--readiness--spánek)
  - [widget-age.js / widget-age-large.js — Virtual Age](#widget-agejs--widget-age-largejs--virtual-age)
  - [widget.js — Kroky dnes](#widgetjs--kroky-dnes)
  - [widget-alarm.js — Alarm panel](#widget-alarmjs--alarm-panel)
- [Lokální vývoj (run-local.mjs)](#lokální-vývoj-run-localmjs)
- [Setup od nuly](#setup-od-nuly)
- [Grábě, do kterých jsme šlápli](#grábě-do-kterých-jsme-šlápli)
- [Kód](#kód)

---

## Jak to funguje

### Řetěz dat

```
Fitbit (náramek)
   ↓  sync přes appku Fitbit
Google Health  (Fitbit už jede pod Googlem, data končí tady)
   ↓  REST: health.googleapis.com/v4
Scriptable na iPhonu  (běží JS, kreslí widget)
   ↓
Widget na ploše
```

Widget **nemá backend**. Skript při každém běhu:

1. **Vymění refresh token za access token** (`POST oauth2.googleapis.com/token`).
   Access token platí ~1 hodinu, takže se neukládá — pořizuje se čerstvý pokaždé.
   Refresh token je ten trvalý, ten je hardcoded ve skriptu.
2. **Stáhne dataPointy** z `https://health.googleapis.com/v4/users/me/dataTypes/{typ}/dataPoints`
   (u kroků a zón přes `dataPoints:dailyRollUp`, což vrací rovnou denní součty).
3. **Přepočítá** to na skóre / metriky (čistá matematika v JS, nic externího).
4. **Poskládá widget** ze Scriptable primitiv (`ListWidget`, `addStack`, `addText`,
   obarvené `Stack` se `size` = pruhy grafu — Scriptable neumí kreslit shapes, takže
   všechny „grafy" jsou obarvené obdélníky).
5. **Uloží výsledek do cache** v Documents adresáři Scriptable.

### Cache a chování při výpadku

| Skript | Cache | TTL | Fallback |
|---|---|---|---|
| `widget-readiness.js` | `fitbit-air-readiness-cache.json` | žádná (fetch při každém běhu) | při chybě nakreslí poslední cache s `⚠︎ offline HH:MM` |
| `widget-age*.js` | `fitbit-air-virtualage-cache.json` | 6 h (`VIRTUAL_AGE_TTL_H`) | totéž |
| `widget.js` | — | — | error widget |

Virtual Age tahá 180 dnů historie, což je desítky HTTP requestů — proto ta 6h cache.
Bez ní by každý refresh widgetu (iOS jich dělá dost) stahoval půl roku dat.

`refreshAfterDate` říká iOS, jak brzy má widget překreslit (15 min kroky / 30 min
readiness / 60 min age). Je to **přání, ne příkaz** — iOS si budget rozhoduje sám,
zvlášť když je telefon v úsporném režimu.

### Proč je to celé tak defenzivní

Google Health API v4 je mladé a schéma dataPointů se liší typ od typu. Skripty proto:

- mají `VALUE_PATH` — explicitní tečkovou cestu k hodnotě (`dailyRestingHeartRate.beatsPerMinute`),
- a když cesta chybí, spustí **rekurzivní heuristiku** (`findNumeric`), která hledá první
  číselný list pod klíčem odpovídajícím `/bpm|heartRate|rmssd|milli|value|percent|grams|kg/i`
  a přeskakuje klíče s datem (`/date|time|interval|offset|year|month|day/i`) — jinak by
  z `{date:{year:2026}, bpm:62}` vytáhla rok 2026,
- každý fetch je v `try/catch` a metrika, která selže, se ze skóre **vypustí a zbytek
  se přenormuje** — widget nikdy nespadne kvůli jednomu typu dat.

Když spustíš skript ručně (▶ ve Scriptable, nebo `node run-local.mjs`), vypíše do konzole
surový JSON jednoho dataPointu od každého typu + diagnostickou tabulku. To je hlavní
nástroj, když něco ukazuje „no data".

---

## Widgety

Všechny sdílejí stejnou noční paletu: gradient `#0b0f16 → #151d2c`, text `#f2f5f9`,
tlumený `#8b93a1`, akcent tyrkysová `#2fd4c6`, zelená „lepší" `#30d158`,
oranžová „horší" `#ff9f0a`.

### `widget-readiness.js` — Readiness + spánek

**Velikost:** medium (široký obdélník) · **Data:** sleep, daily-resting-heart-rate, daily-heart-rate-variability

Vlevo velké Readiness skóre 0–100 s barvou a textovým verdiktem, vpravo poslední noc:
sleep score, délka, čas usnutí → probuzení, proporční bar fází spánku a legenda.
Dole průměry délky spánku za 7 dnů / 1 měsíc / 3 měsíce a řádek `RHR · HRV`.

**Readiness skóre** — tři komponenty, vážené:

| Komponenta | Max bodů | Jak se počítá |
|---|---|---|
| Spánek | 40 | vážený průměr posledních 7 nocí (váha `0.6^i`, tj. včerejšek rozhoduje nejvíc) vůči cíli `SLEEP_TARGET_MIN` (480 min) |
| HRV | 35 | odchylka poslední hodnoty od 14denního baseline; −25 % = 0 bodů, +15 % = plný počet |
| RHR | 25 | totéž obráceně; +8 % nad baseline = 0 bodů, −5 % = plný počet |

Mapování odchylky na body je po částech lineární přes `mapDeviation()`: v bodě
„přesně na baseline" dostaneš 70 % maxima, odtud lineárně nahoru k maximu a dolů k nule.

Komponenta, pro kterou nejsou aspoň 4 dny historie, se označí jako `calibrating`,
dostane neutrálních 70 % a **zbytek se přenormuje na 0–100** — chybějící HRV tedy skóre
nesrazí, jen ho zpřesní míň. Widget to přizná řádkem `calibrating: HRV, RHR`.

**Sleep score** (0–100, samostatné číslo) = délka (50 b, lineárně k 8 h)
+ kvalita (25 b, podíl Deep+REM vůči 40 % spánku) + regenerace (25 b, podíl bdění
v posteli, + 3 body bonus když je RHR pod baseline). Bez záznamu fází (classic sleep)
dostane kvalita neutrálních 12,5.

**Co ladit:** `SLEEP_TARGET_MIN` (cíl spánku), `SLEEP_HISTORY_DAYS` (okno pro průměry),
`MAX` / `NEUTRAL` (váhy komponent).

> Pozn.: ve skriptu zůstala nepoužitá funkce `getVirtualAge()` (odkazuje na
> `buildVirtualAge`, `AGE_CACHE_FILE` a `VIRTUAL_AGE_TTL_H`, které tu nejsou —
> Virtual Age se odstěhoval do vlastního souboru). Nikdy se nevolá, takže nevadí,
> ale klidně ji smaž.

### `widget-age.js` / `widget-age-large.js` — Virtual Age

**Velikost:** `widget-age.js` = medium (rozpis 3 hlavních driverů), `widget-age-large.js` = large
(všech 9 metrik + doporučení). Jinak je logika **identická**, liší se jen `buildWidget()`.

**Data:** sleep, steps, time-in-heart-rate-zone (fallback active-zone-minutes),
exercise, daily-resting-heart-rate, weight, body-fat, vo2-max

> **Disclaimer, který je i v hlavičce skriptu:** „Virtual Age" je **směrový odhad
> z behaviorálních dat**, ne klinicky validované měření biologického věku. Není to
> diagnóza ani predikce délky života. Smysl dává hlavně **pohyb** toho čísla
> (Pace of Aging), ne jeho absolutní hodnota.

**Model:** vezme chronologický věk a přičte k němu součet příspěvků 9 metrik.
Každá metrika má v `AGE_CONFIG` referenci (`ref` = kotva zdravého chování, ne populační
průměr), sklon v letech na jednotku odchylky, a `cap` = strop, kolik let smí sama o sobě
přidat nebo ubrat. **Všechno ladění je na jednom místě v `AGE_CONFIG`**, nic není
zadrátované jinde.

| # | Metrika | Reference | Cap | Zdroj čísla |
|---|---|---|---|---|
| 1 | Délka spánku | 7,5 h (trest pod 7 h i nad 9 h) | ±2 y | Cappuccio, Sleep 2010, U-křivka |
| 2 | Pravidelnost spánku | SD středu spánku 60 min | ±1,5 y | Windred, Sleep 2024 |
| 3 | Kroky | 8 000/den, saturace na 12 000 | ±2 y | Paluch, Lancet Public Health 2022 |
| 4 | Zóny 1–3 (střední) | 150 min/týden | ±1,5 y | WHO 2020 |
| 5 | Zóny 4–5 (intenzivní) | 75 min/týden | ±1,5 y | WHO 2020 |
| 6 | Silový trénink | 60 min/týden | ±1 y | WHO 2020, Momma BJSM 2022 |
| 7 | Klidová tepovka | 60 bpm, +10 bpm ≈ +1 rok | ±2,5 y | meta-analýza CMAJ 2016 |
| 8 | VO2max | 50. percentil dle věku a pohlaví | ±3 y | ACSM / Cooper normy |
| 9 | Tukuprostá hmota (FFMI) | 19 (M) / 15 (F) | ±1 y | Schutz, Int J Obes 2002 |

Detaily, které v tom modelu jsou schválně:

- **Překryv metrik.** RHR a zóny nesou stejný kardiovaskulární signál jako VO2max.
  Když je VO2max k dispozici, jejich příspěvek se násobí 0,7 resp. 0,8, ať se stejná
  informace nezapočítá třikrát.
- **Pace of Aging** = součet příspěvků za 30 dnů minus součet za 180 dnů. Kladné =
  poslední měsíc je horší než půlroční průměr → `worsening`, záporné → `improving`,
  pod 0,3 roku → `stable`. Tohle je to číslo, které dává smysl sledovat.
- **Chybějící metrika = 0 let, ne trest.** Zdroj každého řádku (`API` / `manual` /
  `neutral`) je vidět v diagnostice i ve velkém widgetu. VO2max a tělesný tuk Fitbit Air
  neposílá, proto jsou ve skriptu ruční konstanty `VO2MAX_MANUAL` a `LEAN_MASS_MANUAL_KG`.
- **Zóna LIGHT se do pohybu nepočítá** — to je celodenní klidové pásmo (klidně 15 h/den),
  ne trénink.
- **Silák se pozná regexem** `STRENGTH_RE` přes název aktivity. Fitbit loguje generické
  posilování jako `WORKOUT`, proto je „workout" v seznamu — když si takhle logujete
  i běhání, vyhoďte ho.
- **`MAX_SESSION_MIN = 240`** — zapomenutý časovač umí vyrobit „cvičení" na 44 hodin
  a jedna taková položka rozhodí celý týdenní průměr.
- **Týdenní tempo se dělí délkou okna pokrytého daty, ne počtem dnů se záznamem** —
  den bez tréninku je nula, ne chybějící hodnota. Jinak by 3 tréninky za měsíc
  vyšly jako 3 tréninky týdně.
- **Pravidelnost spánku počítá na cyklické škále** kolem 3:00, aby 23:50 a 00:10
  nebyly 24 hodin od sebe.
- Pod `WINDOW_MIN_DAYS` (14 dnů dat) se celé skóre označí jako `calibrating`.

Velká varianta navíc vypisuje sekci **DO THIS NEXT** — z metrik, které přidávají roky,
udělá konkrétní věty s čísly („Add 47 min/wk of hard cardio (2× 24 min intervals)"),
seřazené podle toho, kolik let daná metrika stojí.

**Co si musíš přenastavit:** `BIRTH_DATE`, `SEX`, `HEIGHT_CM` — jinak ti to počítá můj věk.

### `widget.js` — Kroky dnes

**Velikost:** small · **Data:** steps

Nejjednodušší z celé sady: velké číslo kroků, progress bar k dennímu cíli,
`% of goal` a kolik zbývá. Slouží i jako referenční minimální příklad — celý
řetěz OAuth → fetch → widget má 170 řádků.

Jedna podstatná věc: kroky chodí do Health API **ze dvou zdrojů** — z Fitbitu
a z Apple Health na iPhonu — a sčítaly by se dvakrát. Proto se filtruje
`dataSource.platform === "FITBIT"` (konstanta `PLATFORM`, `null` = sečíst všechno).

**Co ladit:** `STEP_GOAL` (10 000), `PLATFORM`.

### `widget-alarm.js` — Alarm panel

**Velikost:** medium · **Data:** žádná, nepotřebuje ani token

Šest dlaždic s časy. Klepnutí na dlaždici nastaví budík. Poslední dlaždice je
chytrá — spočítá čas „za 8 hodin od teď", zaokrouhlený na 5 minut.

iOS **nedovolí widgetu sáhnout na Hodiny přímo**, takže dlaždice má
`url = shortcuts://run-shortcut?name=Set%20Alarm&input=text&text=06:30`, což spustí
zkratku ve Zkratkách, a ta teprve budík vytvoří.

**Jednorázový setup ve Zkratkách:**
1. Nová zkratka, název **přesně** `Set Alarm` (nebo si změň `SHORTCUT_NAME`).
2. Akce **Vytvořit budík** (Create Alarm), u pole času vyber proměnnou **Vstup zkratky**.
3. V detailech zkratky povol příjem vstupu typu **Text z URL**.

**Co ladit:** `PRESETS` (pole časů `HH:MM`).

---

## Lokální vývoj (`run-local.mjs`)

Vyvíjet widget přes „přepiš skript v telefonu, přidej na plochu, počkej na refresh"
je peklo. `run-local.mjs` proto **nasimuluje Scriptable API v Node.js**, pustí widget
skript proti živému Google Health API a vyrenderuje výsledný strom do `preview.html`.

```bash
node run-local.mjs                 # default: widget-readiness.js
node run-local.mjs widget.js       # jakýkoli jiný skript
node run-local.mjs widget-age.js
open preview.html
```

Jak to funguje: shimy pro `ListWidget`, `WidgetStack`, `WidgetText`, `Color`, `Font`,
`LinearGradient`, `Request` (nad nativním `fetch`), `DateFormatter`, `FileManager`
(cache jde do `$TMPDIR/scriptable-local-cache`) a `Script`. Zdroják widgetu se načte
jako string a spustí přes `new Function(...shims)` — proto skripty nesmí používat
`import`/`export` a musí zůstat top-level `await` v jednom souboru.

Renderer mapuje strom na HTML/flexbox: `Stack` → `display:flex`, `Spacer` bez délky →
`flex:1`, `Spacer(n)` → pevných n px, `size` na stacku → `width`/`height` + `flex:0 0 auto`.

Potřebuješ **Node 18+** (kvůli globálnímu `fetch`). Žádné `npm install`, žádné závislosti.

**Omezení:** rozměry v `renderWidget()` jsou natvrdo medium widget (329×155 px, zoom 2×).
Small a large varianty se vyrenderují, ale v medium rámečku — na kontrolu obsahu
to stačí, na pixel-perfect ladění large widgetu ne. Fonty se taky liší od SF na iOS,
takže odsazení dolaď nakonec na telefonu.

`preview.html` a `widget-preview.png` jsou jen vygenerované výstupy (git je ignoruje), ne zdroj.

---

## Setup od nuly

Počítá s tím, že máš Fitbit, iPhone a Mac. Celé to zabere tak 20 minut, z toho
15 čeká na Googlu.

### 1. Data musí být v Google Health

Fitbit už jede pod Googlem a data končí v Google Health. Ověř si v appce Fitbit,
že jsi přihlášený **Google účtem** (ne starým Fitbit účtem) a že se náramek syncuje.
Widgety čtou z účtu, pod kterým autorizuješ OAuth v kroku 4 — musí to být **ten samý
účet, kde jsou data**, ne pracovní Workspace účet.

### 2. Google Cloud projekt + API

1. [console.cloud.google.com](https://console.cloud.google.com) → nový projekt.
2. **APIs & Services → Library** → najdi **Google Health API** → **Enable**.
   (Starý Google Fit REST `fitness/v1` **nepoužívej** — je deprecated a tohle na něm nejede.)

### 3. OAuth consent screen

**APIs & Services → OAuth consent screen:**

- User type: **External**. (Internal nedokáže autorizovat účet mimo tvoji organizaci —
  tohle nás stálo hodinu.)
- Vyplň název appky a kontaktní maily.
- **Scopes** — přidej tyhle tři:
  ```
  https://www.googleapis.com/auth/googlehealth.activity_and_fitness.readonly
  https://www.googleapis.com/auth/googlehealth.sleep.readonly
  https://www.googleapis.com/auth/googlehealth.health_metrics_and_measurements.readonly
  ```
- Test users: přidej svůj mail.
- **PUBLISH APP** → stav musí být **In production**.

> **Tohle je důležité.** Dokud je appka v režimu *Testing*, **refresh token expiruje
> za 7 dnů** a widget ti jednou týdně chcípne. Poznáš to podle toho, že token response
> obsahuje `refresh_token_expires_in: 604800`. V produkci to pole **není** — to je
> definitivní kontrola, jestli máš trvalý token.

### 4. OAuth klient a refresh token

**APIs & Services → Credentials → Create credentials → OAuth client ID → Web application.**
Do **Authorized redirect URIs** dej `https://developers.google.com/oauthplayground`.
Vypadne Client ID a Client secret.

Teď potřebuješ refresh token. Nejspolehlivější cesta (bez klikání v Playgroundu,
který ti kód umí spálit dřív, než ho stihneš použít):

**a)** Otevři v prohlížeči tuhle URL (doplň si `CLIENT_ID`):

```
https://accounts.google.com/o/oauth2/v2/auth
  ?client_id=CLIENT_ID
  &redirect_uri=https://developers.google.com/oauthplayground
  &response_type=code
  &access_type=offline
  &prompt=consent
  &scope=https://www.googleapis.com/auth/googlehealth.activity_and_fitness.readonly%20https://www.googleapis.com/auth/googlehealth.sleep.readonly%20https://www.googleapis.com/auth/googlehealth.health_metrics_and_measurements.readonly
```

(všechno na jeden řádek, bez mezer a odřádkování)

**b)** Odsouhlas přístup. Skončíš na stránce Playgroundu a v adresním řádku bude
`?code=4/0Ax...`. **Zkopíruj ten kód z URL a v Playgroundu na nic neklikej** — kód je
jednorázový a platí pár minut; když stiskneš „Exchange authorization code for tokens",
spálíš ho a `curl` pak vrátí `invalid_grant`.

**c)** Vyměň kód za tokeny:

```bash
curl -s https://oauth2.googleapis.com/token \
  -d client_id=TVUJ_CLIENT_ID \
  -d client_secret=TVUJ_CLIENT_SECRET \
  -d code='4/0Ax...' \
  -d redirect_uri=https://developers.google.com/oauthplayground \
  -d grant_type=authorization_code
```

Z odpovědi si vezmi **`refresh_token`** (začíná `1//`). Zkontroluj, že v odpovědi
**není** `refresh_token_expires_in` — kdyby tam bylo, vrať se ke kroku 3 a publikuj appku.

### 5. Vlož kredence do skriptů

V každém skriptu (kromě `widget-alarm.js`, ten je nepotřebuje) jsou nahoře tři konstanty:

```js
const CLIENT_ID = "TVUJ_CLIENT_ID.apps.googleusercontent.com";
const CLIENT_SECRET = "TVUJ_CLIENT_SECRET";
const REFRESH_TOKEN = "TVUJ_REFRESH_TOKEN";
```

Ano, secret v klientském skriptu. Je to osobní widget běžící na tvém telefonu,
který čte tvoje vlastní data — jiná cesta bez backendu není. Odpovídá to tomu,
co ten token umí: **read-only přístup ke tvým zdravotním datům**. Nedávej ty soubory
na veřejný GitHub a neposílej je dál. (Proto je v repu `.gitignore` na `.env.local`
a proto v tomhle README kredence nejsou.)

`.env.local` je jen poznámkový lísteček pro tebe — **skripty ho nečtou**, Scriptable
na telefonu k němu nemá přístup.

### 6. Osobní konstanty

Ve `widget-age.js` a `widget-age-large.js`:

```js
const BIRTH_DATE = "1990-01-01";   // YYYY-MM-DD
const SEX = "M";                   // "M" | "F"
const HEIGHT_CM = 180;
const VO2MAX_MANUAL = null;        // např. 45, když ho znáš z jiného měření
const LEAN_MASS_MANUAL_KG = null;  // např. 62
```

Ve `widget.js`: `STEP_GOAL`. Ve `widget-readiness.js`: `SLEEP_TARGET_MIN`.
Ve `widget-alarm.js`: `PRESETS`.

### 7. Vyzkoušej to na Macu

```bash
node run-local.mjs widget.js && open preview.html
```

Když vidíš kroky, máš hotovo. Když ne, konzole ti řekne co — nejčastěji
`Token: invalid_grant` (špatný refresh token) nebo `Health API: ...` (chybí scope
nebo špatné ID datového typu).

### 8. Nasazení do telefonu

1. App Store → **Scriptable** (zdarma).
2. V appce **+** → vlož obsah souboru → pojmenuj skript.
3. **Nejdřív spusť ručně** tlačítkem ▶. Konzole vypíše diagnostiku a surové dataPointy —
   tady se ladí, ne na ploše.
4. Dlouhý stisk plochy → **+** → Scriptable → vyber správnou velikost
   (small pro kroky, medium pro readiness/age/alarm, large pro age-large).
5. Dlouhý stisk widgetu → **Upravit widget** → *Script* = tvůj skript,
   *When Interacting* = **Run Script**.

Nejrychlejší přenos souborů z Macu: iCloud Drive → složka Scriptable, nebo prostě
zkopíruj text a vlož.

---

## Grábě, do kterých jsme šlápli

Tohle všechno je ověřené na živém API (červenec 2026), ne odhad z dokumentace:

- **ID datových typů jsou s pomlčkami:** `daily-resting-heart-rate`,
  `daily-heart-rate-variability`, `time-in-heart-rate-zone`, `active-zone-minutes`,
  `body-fat`, `vo2-max`. camelCase varianty ze schématu (`dailyRestingHeartRate`) vrací
  **400 „Invalid data type ID"** — což vypadá jako chybějící oprávnění, ale je to jen
  jiný zápis. Jednoslovné typy (`steps`, `sleep`, `weight`, `exercise`) fungují obojak.
- **Kroky se dublují.** Chodí z `FITBIT` i z `HEALTH_KIT` (iPhone). Filtruj podle
  `dataSource.platform`.
- **Čísla přicházejí jako stringy** (`"492"`) — vždycky přes `Number()`.
- **Trvání jsou stringy se sekundami** (`"3600s"`) — parsuje se `.replace("s","")`.
- **Stránkování je zrádné.** `pageSize` jde až 10000, **ale `sleep` a `exercise` mají
  tvrdý strop 25 bodů na stránku**. A první stránky umí přijít **prázdné s `nextPageToken`** —
  když skončíš na první prázdné odpovědi, přijdeš o data. Proto se stránkuje víckrát.
- **`exercise` nepodporuje `?filter=`** (vrátí `INVALID_DATA_POINT_FILTER_DATA_TYPE_MEMBER`) —
  musí se stáhnout všechno a okno ořezat až v kódu.
- **`sleep` filtruje jen podle `end_time`:** `sleep.interval.end_time >= "ISO"`.
  `start_time` je pro sleep neplatný.
- **`dataPoints:dailyRollUp` má max rozsah ~58 dnů** (60+ → „Invalid argument"),
  proto se 180denní okno krájí po 45 dnech.
- **Fitbit počítá intenzivní Active Zone Minutes dvojnásobně** — ve fallbacku
  na `active-zone-minutes` se cardio+peak dělí dvěma.
- **Testing režim = token na 7 dnů.** Viz krok 3 výše.
- Když se ztratíš ve schématu, discovery doc funguje:
  `https://health.googleapis.com/$discovery/rest?version=v4`

---

## Kód

Pět widgetů a lokální runner. Zkopíruj do souboru se stejným názvem, doplň
kredence a osobní konstanty. Kód je komentovaný česky.

### `widget-readiness.js` — Readiness + spánek

```js
// =====================================================================
// Fitbit Air — Readiness + spánek (Scriptable, medium widget)
// =====================================================================
// Virtual Age má vlastní skript: widget-age.js
//
// První spuštění: spusť ručně (▶), konzole vypíše surový JSON jednoho
// bodu RHR/HRV a diagnostiku všech komponent readiness skóre.
//
// Co můžeš ladit:
//   SLEEP_TARGET_MIN — cíl délky spánku v minutách (default 480 = 8 h)
//   VALUE_PATH       — cesty k hodnotám, když API změní strukturu
// =====================================================================

const CLIENT_ID = "TVUJ_CLIENT_ID.apps.googleusercontent.com";
const CLIENT_SECRET = "TVUJ_CLIENT_SECRET";
const REFRESH_TOKEN = "TVUJ_REFRESH_TOKEN";

const SLEEP_TARGET_MIN = 480;      // cíl pro sleep score i readiness
const SLEEP_HISTORY_DAYS = 92;     // okno pro průměry délky spánku (7d/1m/3m)

// ----------------------------------------------------- API konstanty
// POZOR: ID datových typů jsou s POMLČKAMI. camelCase varianty vrací
// 400 "Invalid data type ID" — to není chybějící oprávnění, jen jiný zápis.
const API = "https://health.googleapis.com/v4/users/me/dataTypes";
const T = {
  sleep: "sleep",
  rhr: "daily-resting-heart-rate",
  hrv: "daily-heart-rate-variability",
};
// Cesty k hodnotám uvnitř dataPointu. null = hledá rekurzivní heuristika.
const VALUE_PATH = {
  "daily-resting-heart-rate": "dailyRestingHeartRate.beatsPerMinute",
  "daily-heart-rate-variability": "dailyHeartRateVariability.averageHeartRateVariabilityMilliseconds",
};

// ---------------------------------------------------------- readiness
const MAX = { sleep: 40, hrv: 35, rhr: 25 };
const NEUTRAL = { sleep: 0.7 * MAX.sleep, hrv: 0.7 * MAX.hrv, rhr: 0.7 * MAX.rhr };

const CACHE_FILE = "fitbit-air-readiness-cache.json";
const VALUE_KEY_RE = /bpm|heartRate|rmssd|milli|value|percent|grams|kg/i;

function dbg(...args) {
  if (!config.runsInWidget) console.log(args.map(a => typeof a === "string" ? a : JSON.stringify(a)).join(" "));
}

// ---------------------------------------------------------------- OAuth

async function getAccessToken() {
  const req = new Request("https://oauth2.googleapis.com/token");
  req.method = "POST";
  req.headers = { "Content-Type": "application/x-www-form-urlencoded" };
  req.body = [
    `client_id=${encodeURIComponent(CLIENT_ID)}`,
    `client_secret=${encodeURIComponent(CLIENT_SECRET)}`,
    `refresh_token=${encodeURIComponent(REFRESH_TOKEN)}`,
    `grant_type=refresh_token`,
  ].join("&");
  const res = await req.loadJSON();
  if (!res.access_token) throw new Error("Token: " + (res.error_description || res.error || "unknown"));
  return res.access_token;
}

// ------------------------------------------------------------ API fetch

async function fetchDataPoints(token, type, filter, maxPages) {
  const points = [];
  let pageToken = null;
  // sleep/exercise mají tvrdý strop 25 bodů na stránku a první stránky
  // umí být prázdné s nextPageToken, proto se stránkuje víckrát
  for (let page = 0; page < (maxPages ?? 12); page++) {
    let url = `${API}/${type}/dataPoints?pageSize=1000`;
    if (filter) url += "&filter=" + encodeURIComponent(filter);
    if (pageToken) url += "&pageToken=" + encodeURIComponent(pageToken);
    const req = new Request(url);
    req.headers = { "Authorization": "Bearer " + token, "Accept": "application/json" };
    const res = await req.loadJSON();
    if (res.error) throw new Error(`${type}: ${res.error.message || res.error.status}`);
    points.push(...(res.dataPoints ?? []));
    pageToken = res.nextPageToken;
    if (!pageToken) break;
  }
  return points;
}

// Denní agregace. Rozsah je omezený (~58 dnů), proto se okno krájí na kusy.
const ROLLUP_CHUNK_DAYS = 45;

function civilDate(d) {
  return { year: d.getFullYear(), month: d.getMonth() + 1, day: d.getDate() };
}

async function fetchDailyRollUp(token, type, days) {
  const out = [];
  const end = new Date();
  end.setHours(0, 0, 0, 0);
  end.setDate(end.getDate() + 1); // konec je exkluzivní → dnešek se vejde
  let remaining = days;
  while (remaining > 0) {
    const chunk = Math.min(ROLLUP_CHUNK_DAYS, remaining);
    const start = new Date(end);
    start.setDate(start.getDate() - chunk);
    const req = new Request(`${API}/${type}/dataPoints:dailyRollUp`);
    req.method = "POST";
    req.headers = { "Authorization": "Bearer " + token, "Content-Type": "application/json" };
    req.body = JSON.stringify({
      range: { start: { date: civilDate(start) }, end: { date: civilDate(end) } },
      windowSizeDays: 1,
    });
    const res = await req.loadJSON();
    if (res.error) throw new Error(`${type} rollUp: ${res.error.message || res.error.status}`);
    out.push(...(res.rollupDataPoints ?? []));
    end.setDate(end.getDate() - chunk);
    remaining -= chunk;
  }
  return out;
}

// -------------------------------------------- hodnoty a datumy z bodů

function toNum(v) {
  if (typeof v === "number" && isFinite(v)) return v;
  if (typeof v === "string" && /^-?\d+(\.\d+)?$/.test(v)) return Number(v);
  return null;
}

// Klíče, které nesou datum/čas, ne hodnotu — heuristika je přeskakuje,
// jinak by z {date:{year:2026}, bpm:62} vytáhla 2026.
const SKIP_KEY_RE = /date|time|interval|offset|year|month|day/i;

function firstNumericLeaf(obj) {
  if (obj == null || typeof obj !== "object") return toNum(obj);
  for (const [k, v] of Object.entries(obj)) {
    if (SKIP_KEY_RE.test(k)) continue;
    const n = typeof v === "object" ? firstNumericLeaf(v) : toNum(v);
    if (n != null) return n;
  }
  return null;
}

// Najde první číselnou hodnotu pod klíčem odpovídajícím regexu,
// libovolně hluboko. Heuristika pro nepotvrzená pole.
function findNumeric(obj, re) {
  if (obj == null || typeof obj !== "object") return null;
  for (const [k, v] of Object.entries(obj)) {
    if (re.test(k) && !SKIP_KEY_RE.test(k)) {
      const n = typeof v === "object" ? (findNumeric(v, re) ?? firstNumericLeaf(v)) : toNum(v);
      if (n != null) return n;
    }
  }
  for (const [k, v] of Object.entries(obj)) {
    if (SKIP_KEY_RE.test(k)) continue;
    if (typeof v === "object") {
      const n = findNumeric(v, re);
      if (n != null) return n;
    }
  }
  return null;
}

function getByPath(obj, path) {
  return path.split(".").reduce((o, k) => (o == null ? null : o[k]), obj);
}

// Datum bodu: nejdřív civilní {year,month,day}, pak ISO string pod
// klíčem s date/time (endTime má přednost před startTime).
function findPointDate(obj) {
  const civil = (function walk(o) {
    if (o == null || typeof o !== "object") return null;
    const y = toNum(o.year), m = toNum(o.month), d = toNum(o.day);
    if (y != null && m != null && d != null) return new Date(y, m - 1, d);
    for (const v of Object.values(o)) {
      if (typeof v === "object") { const r = walk(v); if (r) return r; }
    }
    return null;
  })(obj);
  if (civil) return civil;
  for (const key of ["endTime", "startTime", "physicalTime"]) {
    const iso = (function walk(o) {
      if (o == null || typeof o !== "object") return null;
      if (typeof o[key] === "string") return o[key];
      for (const v of Object.values(o)) {
        if (typeof v === "object") { const r = walk(v); if (r) return r; }
      }
      return null;
    })(obj);
    if (iso) { const d = new Date(iso); if (!isNaN(d)) return d; }
  }
  return null;
}

function dayKey(date) {
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}`;
}

function daysAgoKey(n) {
  const d = new Date();
  d.setDate(d.getDate() - n);
  return dayKey(d);
}

// dayKey -> hodnota; neřeší pořadí z API
function parseDailySeries(points, type) {
  const byDay = {};
  for (const p of points) {
    const d = findPointDate(p);
    if (!d) continue;
    const path = VALUE_PATH[type];
    const v = path
      ? (toNum(getByPath(p, path)) ?? firstNumericLeaf(getByPath(p, path)))
      : findNumeric(p, VALUE_KEY_RE);
    if (v != null) byDay[dayKey(d)] = v;
  }
  return byDay;
}

// ----------------------------------------------------------- spánek

// Lokální čas z ISO + utcOffset ("7200s"). Když offset chybí, použije se
// časové pásmo zařízení (Europe/Prague).
function localParts(iso, offsetStr) {
  const t = new Date(iso);
  if (isNaN(t)) return null;
  const offSec = offsetStr ? toNum(String(offsetStr).replace("s", "")) : null;
  if (offSec == null) return { date: t, minutes: t.getHours() * 60 + t.getMinutes() };
  const shifted = new Date(t.getTime() + offSec * 1000);
  return { date: t, minutes: shifted.getUTCHours() * 60 + shifted.getUTCMinutes() };
}

// Hlavní spánek pro každý lokální den (den = kalendářní den endTime).
function parseSleep(points) {
  const byDay = {};
  for (const p of points) {
    const s = p.sleep;
    const sum = s?.summary;
    const endIso = s?.interval?.endTime;
    if (!sum || !endIso) continue;
    const end = new Date(endIso);
    if (isNaN(end)) continue;
    const stages = {};
    for (const st of sum.stagesSummary ?? []) stages[st.type] = toNum(st.minutes) ?? 0;

    // střed spánku v lokálních minutách, pro výpočet pravidelnosti
    const startLocal = localParts(s.interval.startTime, s.interval.startUtcOffset);
    const endLocal = localParts(endIso, s.interval.endUtcOffset);
    let midpoint = null;
    if (startLocal && endLocal) {
      let sm = startLocal.minutes, em = endLocal.minutes;
      if (em < sm) em += 1440;            // přes půlnoc
      midpoint = ((sm + em) / 2) % 1440;
    }

    const rec = {
      minutesAsleep: toNum(sum.minutesAsleep) ?? 0,
      minutesAwake: toNum(sum.minutesAwake) ?? 0,
      minutesInSleepPeriod: toNum(sum.minutesInSleepPeriod) ?? 0,
      deep: stages.DEEP ?? null,
      rem: stages.REM ?? null,
      hasStages: s.type === "STAGES" && ("DEEP" in stages || "REM" in stages),
      midpoint,
      start: s.interval?.startTime && !isNaN(new Date(s.interval.startTime)) ? new Date(s.interval.startTime) : null,
      end,
    };
    const key = dayKey(end);
    // víc sessions za den (šlofíky) -> bereme tu nejdelší (hlavní spánek)
    if (!byDay[key] || rec.minutesInSleepPeriod > byDay[key].minutesInSleepPeriod) byDay[key] = rec;
  }
  return byDay;
}

// Průměrná délka spánku za posledních N dnů. Průměruje se jen přes noci,
// které mají záznam — chybějící noc průměr nestahuje k nule.
function avgSleep(sleepByDay, days) {
  const from = daysAgoKey(days - 1);
  const vals = Object.keys(sleepByDay).filter(k => k >= from).map(k => sleepByDay[k].minutesAsleep);
  return vals.length ? Math.round(vals.reduce((a, b) => a + b, 0) / vals.length) : null;
}

// ------------------------------------------------------------- skóre

const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));

// Po částech lineární mapování odchylky od baseline na body:
// (zeroAt, 0) — (0, 0.7*max) — (maxAt, max)
function mapDeviation(dev, zeroAt, maxAt, max) {
  const beyond = (edge) => (maxAt > zeroAt ? dev >= edge : dev <= edge);
  if (beyond(maxAt)) return max;
  if (maxAt > zeroAt ? dev <= zeroAt : dev >= zeroAt) return 0;
  const neutral = 0.7 * max;
  if (dev === 0) return neutral;
  if ((dev > 0) === (maxAt > 0)) return neutral + (max - neutral) * (dev / maxAt);
  return neutral * (1 - dev / zeroAt);
}

function computeSleepScore(night, rhrLast, rhrBaseline) {
  if (!night) return null;
  const asleep = night.minutesAsleep;
  const duration = clamp(50 * asleep / SLEEP_TARGET_MIN, 0, 50);
  let quality;
  if (night.hasStages && asleep > 0) {
    const share = ((night.deep ?? 0) + (night.rem ?? 0)) / asleep;
    quality = clamp(25 * share / 0.40, 0, 25);
  } else {
    quality = 12.5; // bez fází (classic záznam) neutrál
  }
  const awakeShare = night.minutesInSleepPeriod > 0 ? night.minutesAwake / night.minutesInSleepPeriod : 0;
  let restoration = 22 * (1 - clamp(awakeShare / 0.20, 0, 1));
  if (rhrLast != null && rhrBaseline != null && rhrLast < rhrBaseline) restoration += 3;
  restoration = clamp(restoration, 0, 25);
  dbg(`  spánek-skóre: délka ${duration.toFixed(1)}/50, kvalita ${quality.toFixed(1)}/25, regenerace ${restoration.toFixed(1)}/25`);
  return Math.round(clamp(duration + quality + restoration, 0, 100));
}

// Poslední hodnota + baseline (průměr až 14 předchozích dnů) z denní řady
function lastAndBaseline(byDay) {
  const days = Object.keys(byDay).sort().reverse();
  if (!days.length) return { last: null, baseline: null, historyDays: 0 };
  const last = byDay[days[0]];
  const prev = days.slice(1, 15).map(d => byDay[d]);
  const baseline = prev.length ? prev.reduce((a, b) => a + b, 0) / prev.length : null;
  return { last, baseline, historyDays: prev.length };
}

// Komponenty, pro které zařízení data neposílá, se ze skóre vypustí
// a zbytek se přenormuje na 0–100.
function computeReadiness(sleepByDay, rhrSeries, hrvSeries) {
  const calibrating = [];
  const comps = [];

  const nights = Object.keys(sleepByDay).sort().reverse().slice(0, 7).map(k => sleepByDay[k].minutesAsleep);
  if (nights.length >= 4) {
    let wSum = 0, vSum = 0;
    nights.forEach((v, i) => { const w = Math.pow(0.6, i); wSum += w; vSum += w * v; });
    const wAvg = vSum / wSum;
    const c = MAX.sleep * clamp(wAvg / SLEEP_TARGET_MIN, 0, 1);
    comps.push({ score: c, max: MAX.sleep });
    dbg(`  readiness/spánek: ${nights.length} nocí, váž. průměr ${wAvg.toFixed(0)} min -> ${c.toFixed(1)}/${MAX.sleep}`);
  } else if (nights.length > 0) {
    comps.push({ score: NEUTRAL.sleep, max: MAX.sleep });
    calibrating.push("sleep");
  }

  const hrv = lastAndBaseline(hrvSeries);
  if (hrv.last != null && hrv.baseline != null && hrv.historyDays >= 4) {
    const dev = (hrv.last - hrv.baseline) / hrv.baseline;
    const c = mapDeviation(dev, -0.25, 0.15, MAX.hrv);
    comps.push({ score: c, max: MAX.hrv });
    dbg(`  readiness/HRV: ${hrv.last} vs baseline ${hrv.baseline.toFixed(1)} (${(dev * 100).toFixed(1)} %) -> ${c.toFixed(1)}/${MAX.hrv}`);
  } else if (hrv.last != null) {
    comps.push({ score: NEUTRAL.hrv, max: MAX.hrv });
    calibrating.push("HRV");
  }

  const rhr = lastAndBaseline(rhrSeries);
  if (rhr.last != null && rhr.baseline != null && rhr.historyDays >= 4) {
    const dev = (rhr.last - rhr.baseline) / rhr.baseline;
    const c = mapDeviation(dev, 0.08, -0.05, MAX.rhr);
    comps.push({ score: c, max: MAX.rhr });
    dbg(`  readiness/RHR: ${rhr.last} vs baseline ${rhr.baseline.toFixed(1)} (${(dev * 100).toFixed(1)} %) -> ${c.toFixed(1)}/${MAX.rhr}`);
  } else if (rhr.last != null) {
    comps.push({ score: NEUTRAL.rhr, max: MAX.rhr });
    calibrating.push("RHR");
  }

  const maxSum = comps.reduce((a, c) => a + c.max, 0);
  const scoreSum = comps.reduce((a, c) => a + c.score, 0);
  return {
    score: maxSum ? Math.round(clamp(100 * scoreSum / maxSum, 0, 100)) : null,
    calibrating,
    sleepOnly: maxSum > 0 && maxSum === MAX.sleep,
    rhrLast: rhr.last, rhrBaseline: rhr.baseline,
    hrvLast: hrv.last,
  };
}

// -------------------------------------------------------------- cache

function cachePath(file) {
  const fm = FileManager.local();
  return fm.joinPath(fm.documentsDirectory(), file);
}

function saveCache(file, vm) {
  try { FileManager.local().writeString(cachePath(file), JSON.stringify(vm)); }
  catch (e) { dbg("cache write selhal:", String(e)); }
}

function loadCache(file) {
  try {
    const fm = FileManager.local();
    if (!fm.fileExists(cachePath(file))) return null;
    return JSON.parse(fm.readString(cachePath(file)));
  } catch (e) { return null; }
}

// Virtual Age se hýbe pomalu — přepočítává se nejvýš jednou za VIRTUAL_AGE_TTL_H,
// jinak by každý refresh widgetu stahoval 180 dnů dat.
async function getVirtualAge(token) {
  const cached = loadCache(AGE_CACHE_FILE);
  if (cached?.computedAt) {
    const ageH = (Date.now() - new Date(cached.computedAt).getTime()) / 3600e3;
    if (ageH < VIRTUAL_AGE_TTL_H) {
      dbg(`Virtual Age z cache (stará ${ageH.toFixed(1)} h)`);
      return cached;
    }
  }
  try {
    const fresh = await buildVirtualAge(token);
    saveCache(AGE_CACHE_FILE, fresh);
    return fresh;
  } catch (e) {
    dbg("Virtual Age selhal:", String(e));
    return cached ? { ...cached, stale: true } : null;
  }
}

// --------------------------------------------------------- sběr dat

async function buildData() {
  const token = await getAccessToken();
  const failures = [];

  let sleepByDay = {};
  try {
    const since = new Date(Date.now() - SLEEP_HISTORY_DAYS * 864e5).toISOString().replace(/\.\d{3}Z$/, "Z");
    const pts = await fetchDataPoints(token, T.sleep, `sleep.interval.end_time >= "${since}"`);
    if (pts.length && !config.runsInWidget) dbg("RAW sleep dataPoint:\n" + JSON.stringify(pts[0], null, 2).slice(0, 700));
    sleepByDay = parseSleep(pts);
  } catch (e) { failures.push("spánek"); dbg("sleep fetch selhal:", String(e)); }

  const series = {};
  for (const type of [T.rhr, T.hrv]) {
    try {
      series[type] = parseDailySeries(await fetchDataPoints(token, type, null, 6), type);
    } catch (e) { series[type] = {}; failures.push(type); dbg(`${type} fetch selhal:`, String(e)); }
  }

  if (failures.length === 3) throw new Error("všechna API volání selhala");

  dbg("--- diagnostika ---");
  const readiness = computeReadiness(sleepByDay, series[T.rhr], series[T.hrv]);

  const nightKeys = Object.keys(sleepByDay).sort().reverse();
  const lastNight = nightKeys.length ? sleepByDay[nightKeys[0]] : null;
  const sleepScore = computeSleepScore(lastNight, readiness.rhrLast, readiness.rhrBaseline);

  return {
    fetchedAt: new Date().toISOString(),
    stale: false,
    readiness: readiness.score,
    calibrating: readiness.calibrating,
    sleepOnly: readiness.sleepOnly,
    sleepScore,
    minutesAsleep: lastNight?.minutesAsleep ?? null,
    minutesAwake: lastNight?.minutesAwake ?? null,
    deep: lastNight?.deep ?? null,
    rem: lastNight?.rem ?? null,
    sleepStart: lastNight?.start ? lastNight.start.toISOString() : null,
    sleepEnd: lastNight?.end ? lastNight.end.toISOString() : null,
    rhr: readiness.rhrLast,
    hrv: readiness.hrvLast,
    sleepAvg7: avgSleep(sleepByDay, 7),
    sleepAvg30: avgSleep(sleepByDay, 30),
    sleepAvg90: avgSleep(sleepByDay, 90),
  };
}

// ------------------------------------------------------------ vzhled

const UI = {
  bgTop: "#0b0f16", bgBottom: "#151d2c",
  text: "#f2f5f9", dim: "#8b93a1", faint: "#525a68",
  deep: "#4f7cff", rem: "#9a7cff", light: "#3a4f7a", awake: "#ff8a5c",
  track: "#222b3a",
};

function readinessColor(score) {
  if (score <= 29) return "#ff453a";
  if (score <= 64) return "#ffd60a";
  return "#30d158";
}

function statusText(score) {
  if (score == null) return "no data";
  if (score <= 29) return "Rest day";
  if (score <= 64) return "Take it easy";
  return "Ready to train";
}

// -------------------------------------------------------------- widget

function fmtDuration(min) {
  if (min == null) return "—";
  return `${Math.floor(min / 60)}h ${Math.round(min % 60)}m`;
}

function fmtStage(min) {
  if (min == null) return "—";
  const m = Math.round(min);
  return m >= 60 ? `${Math.floor(m / 60)}h${String(m % 60).padStart(2, "0")}m` : `${m}m`;
}

function nightGradient() {
  const g = new LinearGradient();
  g.colors = [new Color(UI.bgTop), new Color(UI.bgBottom)];
  g.locations = [0, 1];
  g.startPoint = new Point(0, 0);
  g.endPoint = new Point(0, 1);
  return g;
}

function line(stack, alignRight) {
  const l = stack.addStack();
  l.layoutHorizontally();
  l.centerAlignContent();
  if (alignRight) l.addSpacer();
  return l;
}

function txt(stack, text, font, colorCss) {
  const t = stack.addText(text);
  t.font = font;
  t.textColor = new Color(colorCss);
  return t;
}

function legendItem(l, colorCss, label, minutes) {
  txt(l, "●", Font.systemFont(8), colorCss);
  txt(l, ` ${label} ${fmtStage(minutes)}`, Font.mediumSystemFont(10), UI.dim);
}

// Podpis widgetu: složení noci jako proporční bar
function addStageBar(stack, vm, width) {
  const deep = vm.deep ?? 0, rem = vm.rem ?? 0;
  const light = Math.max(0, (vm.minutesAsleep ?? 0) - deep - rem);
  const awake = vm.minutesAwake ?? 0;
  const segs = [[deep, UI.deep], [rem, UI.rem], [light, UI.light], [awake, UI.awake]].filter(([m]) => m > 0);
  const l = line(stack, true);
  const bar = l.addStack();
  bar.layoutHorizontally();
  bar.spacing = 1;
  if (!segs.length) {
    bar.size = new Size(width, 6);
    bar.backgroundColor = new Color(UI.track);
    bar.cornerRadius = 3;
    return;
  }
  const total = segs.reduce((a, [m]) => a + m, 0);
  const avail = width - (segs.length - 1);
  for (const [m, c] of segs) {
    const s = bar.addStack();
    s.size = new Size(Math.max(3, Math.round(avail * m / total)), 6);
    s.backgroundColor = new Color(c);
    s.cornerRadius = 3;
  }
}

function addTopRow(w, vm, barWidth) {
  const main = w.addStack();
  main.layoutHorizontally();

  const left = main.addStack();
  left.layoutVertically();
  txt(left, "READINESS", Font.semiboldSystemFont(10), UI.dim);
  left.addSpacer(1);
  txt(left, String(vm.readiness ?? "—"), Font.heavySystemFont(46),
    vm.readiness != null ? readinessColor(vm.readiness) : UI.dim);
  left.addSpacer(1);
  txt(left, statusText(vm.readiness), Font.mediumSystemFont(11), UI.text);
  if (vm.calibrating?.length) {
    left.addSpacer(1);
    const cal = txt(left, "calibrating: " + vm.calibrating.join(", "), Font.systemFont(8), UI.faint);
    cal.lineLimit = 1;
    cal.minimumScaleFactor = 0.6;
  }

  main.addSpacer();

  const right = main.addStack();
  right.layoutVertically();
  const head = line(right, true);
  txt(head, "SLEEP", Font.semiboldSystemFont(10), UI.dim);
  head.addSpacer(5);
  txt(head, String(vm.sleepScore ?? "—"), Font.semiboldSystemFont(12), UI.text);
  right.addSpacer(1);
  txt(line(right, true), fmtDuration(vm.minutesAsleep), Font.boldSystemFont(22), UI.text);
  if (vm.sleepStart && vm.sleepEnd) {
    right.addSpacer(1);
    const tf = new DateFormatter();
    tf.dateFormat = "HH:mm";
    txt(line(right, true), `${tf.string(new Date(vm.sleepStart))} → ${tf.string(new Date(vm.sleepEnd))}`,
      Font.systemFont(10), UI.dim);
  }
  right.addSpacer(5);
  addStageBar(right, vm, barWidth);
  right.addSpacer(4);
  const lightMin = vm.minutesAsleep != null
    ? Math.max(0, vm.minutesAsleep - (vm.deep ?? 0) - (vm.rem ?? 0)) : null;
  const l1 = line(right, true);
  legendItem(l1, UI.deep, "Deep", vm.deep);
  l1.addSpacer(8);
  legendItem(l1, UI.rem, "REM", vm.rem);
  right.addSpacer(2);
  const l2 = line(right, true);
  legendItem(l2, UI.light, "Light", lightMin);
  l2.addSpacer(8);
  legendItem(l2, UI.awake, "Awake", vm.minutesAwake);
}

function avgItem(l, label, minutes) {
  txt(l, label + " ", Font.mediumSystemFont(9), UI.faint);
  txt(l, fmtDuration(minutes), Font.semiboldSystemFont(10), UI.text);
}

// Průměry délky spánku: 7 dnů / 1 měsíc / 3 měsíce
function addAvgRow(w, vm) {
  const l = w.addStack();
  l.layoutHorizontally();
  l.centerAlignContent();
  txt(l, "AVG SLEEP", Font.semiboldSystemFont(9), UI.dim);
  l.addSpacer();
  avgItem(l, "7d", vm.sleepAvg7);
  l.addSpacer(10);
  avgItem(l, "1m", vm.sleepAvg30);
  l.addSpacer(10);
  avgItem(l, "3m", vm.sleepAvg90);
}

function addFooter(w, vm) {
  const foot = w.addStack();
  foot.layoutHorizontally();
  foot.centerAlignContent();
  txt(foot,
    vm.rhr == null && vm.hrv == null
      ? (vm.sleepOnly ? "score from sleep history" : "no HR data")
      : `RHR ${vm.rhr != null ? Math.round(vm.rhr) : "—"} · HRV ${vm.hrv != null ? Math.round(vm.hrv) + " ms" : "—"}`,
    Font.systemFont(10), UI.dim);
  foot.addSpacer();
  const df = new DateFormatter();
  df.dateFormat = "HH:mm";
  const when = df.string(new Date(vm.fetchedAt));
  txt(foot, vm.stale ? `⚠︎ offline ${when}` : when, Font.systemFont(8), vm.stale ? "#ff9f0a" : UI.faint);
}

function buildWidget(vm) {
  const w = new ListWidget();
  w.backgroundGradient = nightGradient();
  w.refreshAfterDate = new Date(Date.now() + 30 * 60 * 1000);
  w.setPadding(13, 16, 10, 16);
  addTopRow(w, vm, 128);
  w.addSpacer();
  addAvgRow(w, vm);
  w.addSpacer(3);
  addFooter(w, vm);
  return w;
}

function buildErrorWidget(message) {
  const w = new ListWidget();
  w.backgroundGradient = nightGradient();
  w.setPadding(13, 16, 10, 16);
  const t = w.addText("⚠️ Fitbit widget — error");
  t.font = Font.mediumSystemFont(12);
  t.textColor = new Color("#ff9f0a");
  w.addSpacer(4);
  const m = w.addText(message);
  m.font = Font.systemFont(10);
  m.textColor = new Color(UI.text);
  m.minimumScaleFactor = 0.5;
  return w;
}

// ---------------------------------------------------------------- main

let widget;
try {
  const vm = await buildData();
  saveCache(CACHE_FILE, vm);
  widget = buildWidget(vm);
} catch (e) {
  dbg("živá data selhala:", String(e));
  const cached = loadCache(CACHE_FILE);
  if (cached) {
    cached.stale = true;
    widget = buildWidget(cached);
  } else {
    widget = buildErrorWidget(String(e.message || e));
  }
}

if (config.runsInWidget) Script.setWidget(widget);
else await widget.presentMedium();
Script.complete();
```

### `widget-age.js` — Virtual Age (medium)

```js
// =====================================================================
// Fitbit Air — Virtual Age (Scriptable, široký widget přes celý řádek)
// =====================================================================
// DISCLAIMER: "Virtual Age" is a DIRECTIONAL ESTIMATE built from behaviour
// data, not a validated biological-age measurement. It has not been
// clinically validated, it is not a diagnosis, and the year values are a
// rough translation of epidemiological associations — not a prediction of
// your lifespan. Treat movements in the number (Pace of Aging) as more
// meaningful than the number itself.
//
// ---------------------------------------------------------------------
// TUNING — everything lives in one place: AGE_CONFIG (below the manual
// constants). Each metric has a `ref` (the healthy-behaviour break-even
// anchor, NOT a population average), a slope in years-per-deviation, and
// a `cap` limiting how many years that single metric may add or remove.
// Sources are cited in a comment next to each value. Change a number
// there and the whole model follows — nothing is hardcoded elsewhere.
//
// READING THE DIAGNOSTIC TABLE — run the script manually (▶) and the
// console prints one row per metric:
//     metric | window | avg value | reference | years | source
//   · window = how many days of data actually existed (target 180)
//   · years  = signed contribution; negative means "younger"
//   · source = API / manual (your constant) / neutral (no data → 0 years)
// Below the table: chronological age, summed contributions, Virtual Age,
// and the Pace of Aging (30-day contributions minus 180-day).
//
// FIRST RUN — the console also dumps one raw dataPoint per type. If a
// metric shows "neutral" but you know the data exists, look at that dump
// and put the correct dotted path into VALUE_PATH.
//
// Readiness + spánek žijí v samostatném skriptu widget-readiness.js;
// tenhle soubor je jen Virtual Age, běží samostatně a má vlastní 6h cache.
// =====================================================================

const CLIENT_ID = "TVUJ_CLIENT_ID.apps.googleusercontent.com";
const CLIENT_SECRET = "TVUJ_CLIENT_SECRET";
const REFRESH_TOKEN = "TVUJ_REFRESH_TOKEN";

// ------------------------------------------------- osobní konstanty
const BIRTH_DATE = "1990-01-01";   // YYYY-MM-DD
const SEX = "M";                   // "M" | "F"
const HEIGHT_CM = 180;             // pro index tukuprosté hmoty

// Volitelné ruční hodnoty — API je pro tento účet nevrací.
// null = metrika se bere jako neutrální (0 let), stejně jako to dělá
// WHOOP s chybějící tukuprostou hmotou.
const VO2MAX_MANUAL = null;        // např. 45 (ml/kg/min)
const LEAN_MASS_MANUAL_KG = null;  // např. 62 (kg tukuprosté hmoty)

// ----------------------------------------------------- API konstanty
// POZOR: ID datových typů jsou s POMLČKAMI. camelCase varianty vrací
// 400 "Invalid data type ID" — to není chybějící oprávnění, jen jiný zápis.
const API = "https://health.googleapis.com/v4/users/me/dataTypes";
const T = {
  sleep: "sleep",
  rhr: "daily-resting-heart-rate",
  hrv: "daily-heart-rate-variability",
  steps: "steps",
  zones: "time-in-heart-rate-zone",   // fallback: active-zone-minutes
  zonesFallback: "active-zone-minutes",
  exercise: "exercise",
  weight: "weight",
  bodyFat: "body-fat",
};
// VO2max: přesné ID nepotvrzeno, zkouší se v tomto pořadí. Až zjistíš
// z konzole, které vrací data, nech tady jen to jedno.
const DATA_TYPE_VO2 = ["vo2-max", "daily-vo2-max", "run-vo2-max"];

// Cesty k hodnotám uvnitř dataPointu. null = hledá rekurzivní heuristika.
const VALUE_PATH = {
  "daily-resting-heart-rate": "dailyRestingHeartRate.beatsPerMinute",
  "daily-heart-rate-variability": "dailyHeartRateVariability.averageHeartRateVariabilityMilliseconds",
  "weight": "weight.weightGrams",
  "body-fat": null,
  "vo2-max": null,
  "daily-vo2-max": null,
  "run-vo2-max": null,
};

// Které aktivity se počítají jako silový trénink. Fitbit generické posilování
// loguje jako WORKOUT / "Workout", proto je "workout" v seznamu — pokud
// chodíš na "Workout" i běhat na pásu, vyhoď ho odsud.
const STRENGTH_RE = /weight|strength|crossfit|pilates|yoga|functional|workout/i;

// Zapomenutý časovač umí vyrobit "cvičení" dlouhé 44 hodin — jedna
// taková položka jinak rozhodí celý týdenní průměr.
const MAX_SESSION_MIN = 240;

const AGE_CACHE_FILE = "fitbit-air-virtualage-cache.json";
// Klíče, pod kterými heuristika hledá číselnou hodnotu, když VALUE_PATH chybí.
const VALUE_KEY_RE = /bpm|heartRate|rmssd|milli|value|percent|grams|kg/i;

const WINDOW_DAYS = 180;      // cílové okno
const WINDOW_MIN_DAYS = 14;   // pod tím je celé skóre "calibrating"
const PACE_WINDOW_DAYS = 30;  // krátké okno pro Pace of Aging
const VIRTUAL_AGE_TTL_H = 6;  // jak často se přepočítává (hodiny)

// =====================================================================
// AGE_CONFIG — jediné místo pro ladění modelu
// =====================================================================
const AGE_CONFIG = {
  // Klidová tepová frekvence: +10 bpm nad referencí ≈ +1 rok
  // (meta-analýza všech příčin úmrtnosti, doi:10.1503/cmaj.150535)
  rhr: { ref: 60, yearsPer10Bpm: 1.0, cap: 2.5 },

  // Délka spánku: U-křivka úmrtnosti (Cappuccio et al., Sleep 2010,
  // doi:10.1093/sleep/33.5.585). Trest pod 7 h i nad 9 h, malý bonus u 7,5 h.
  sleepDuration: {
    refMin: 450, lowMin: 420, highMin: 540,
    yearsPerHourBelow: 0.75, yearsPerHourAbove: 0.5,
    bonusAtRef: 0.25, cap: 2,
  },

  // Pravidelnost spánku: směrodatná odchylka středu spánku. Nepravidelnost
  // je nezávislý rizikový faktor (Windred et al., Sleep 2024, doi:10.1093/sleep/zsad253).
  sleepConsistency: { refStdMin: 60, yearsPer30Min: 0.4, cap: 1.5 },

  // Kroky: dávka-odpověď s nasycením kolem 8–12 tis. (Paluch et al.,
  // Lancet Public Health 2022, doi:10.1016/S2468-2667(21)00302-9)
  steps: { ref: 8000, yearsPer2000Below: 0.6, yearsPer2000Above: 0.3, saturateAt: 12000, cap: 2 },

  // Pohyb podle zón: doporučení WHO 2020 (150 min středně / 75 min intenzivně týdně)
  zones13: { refWeeklyMin: 150, cap: 1.5 },
  zones45: { refWeeklyMin: 75, cap: 1.5 },

  // Silový trénink 2× týdně ≈ 60 min (WHO 2020; Momma et al., BJSM 2022,
  // doi:10.1136/bjsports-2021-105061)
  strength: { refWeeklyMin: 60, cap: 1 },

  // VO2max — nejsilnější jednotlivý prediktor, proto nejvyšší strop.
  // Referenční 50. percentil dle věku a pohlaví (ACSM/Cooper Institute normy).
  vo2max: { yearsPerDecile: 0.8, cap: 3 },

  // Tukuprostá hmota: index FFMI = LBM / výška². Referenční hodnoty
  // Schutz et al., Int J Obes 2002 (doi:10.1038/sj.ijo.0801870).
  leanMass: { refFFMI: { M: 19, F: 15 }, unitsPerCap: 3, cap: 1 },

  // Metriky se překrývají — RHR i zóny nesou stejný kardiovaskulární signál
  // jako VO2max. Když je VO2max k dispozici, jejich váhu srazíme, ať se
  // stejná informace nezapočítá třikrát. Hrubá náhrada za strukturní
  // modelování, které používá WHOOP.
  overlap: { rhrWhenVo2: 0.7, zonesWhenVo2: 0.8 },
};

// VO2max 50. percentil (ml/kg/min) podle věku a pohlaví + krok na decil.
// Zdroj: ACSM's Guidelines for Exercise Testing and Prescription / Cooper norms.
const VO2_NORMS = {
  M: { 20: 45, 30: 43, 40: 40, 50: 36, 60: 32, 70: 28 },
  F: { 20: 38, 30: 36, 40: 33, 50: 30, 60: 27, 70: 24 },
};
const VO2_DECILE_STEP = { M: 3.5, F: 3.0 };

function dbg(...args) {
  if (!config.runsInWidget) console.log(args.map(a => typeof a === "string" ? a : JSON.stringify(a)).join(" "));
}

// ---------------------------------------------------------------- OAuth

async function getAccessToken() {
  const req = new Request("https://oauth2.googleapis.com/token");
  req.method = "POST";
  req.headers = { "Content-Type": "application/x-www-form-urlencoded" };
  req.body = [
    `client_id=${encodeURIComponent(CLIENT_ID)}`,
    `client_secret=${encodeURIComponent(CLIENT_SECRET)}`,
    `refresh_token=${encodeURIComponent(REFRESH_TOKEN)}`,
    `grant_type=refresh_token`,
  ].join("&");
  const res = await req.loadJSON();
  if (!res.access_token) throw new Error("Token: " + (res.error_description || res.error || "unknown"));
  return res.access_token;
}

// ------------------------------------------------------------ API fetch

async function fetchDataPoints(token, type, filter, maxPages) {
  const points = [];
  let pageToken = null;
  // sleep/exercise mají tvrdý strop 25 bodů na stránku a první stránky
  // umí být prázdné s nextPageToken, proto se stránkuje víckrát
  for (let page = 0; page < (maxPages ?? 12); page++) {
    let url = `${API}/${type}/dataPoints?pageSize=1000`;
    if (filter) url += "&filter=" + encodeURIComponent(filter);
    if (pageToken) url += "&pageToken=" + encodeURIComponent(pageToken);
    const req = new Request(url);
    req.headers = { "Authorization": "Bearer " + token, "Accept": "application/json" };
    const res = await req.loadJSON();
    if (res.error) throw new Error(`${type}: ${res.error.message || res.error.status}`);
    points.push(...(res.dataPoints ?? []));
    pageToken = res.nextPageToken;
    if (!pageToken) break;
  }
  return points;
}

// Denní agregace. Rozsah je omezený (~58 dnů), proto se okno krájí na kusy.
const ROLLUP_CHUNK_DAYS = 45;

function civilDate(d) {
  return { year: d.getFullYear(), month: d.getMonth() + 1, day: d.getDate() };
}

async function fetchDailyRollUp(token, type, days) {
  const out = [];
  const end = new Date();
  end.setHours(0, 0, 0, 0);
  end.setDate(end.getDate() + 1); // konec je exkluzivní → dnešek se vejde
  let remaining = days;
  while (remaining > 0) {
    const chunk = Math.min(ROLLUP_CHUNK_DAYS, remaining);
    const start = new Date(end);
    start.setDate(start.getDate() - chunk);
    const req = new Request(`${API}/${type}/dataPoints:dailyRollUp`);
    req.method = "POST";
    req.headers = { "Authorization": "Bearer " + token, "Content-Type": "application/json" };
    req.body = JSON.stringify({
      range: { start: { date: civilDate(start) }, end: { date: civilDate(end) } },
      windowSizeDays: 1,
    });
    const res = await req.loadJSON();
    if (res.error) throw new Error(`${type} rollUp: ${res.error.message || res.error.status}`);
    out.push(...(res.rollupDataPoints ?? []));
    end.setDate(end.getDate() - chunk);
    remaining -= chunk;
  }
  return out;
}

// -------------------------------------------- hodnoty a datumy z bodů

function toNum(v) {
  if (typeof v === "number" && isFinite(v)) return v;
  if (typeof v === "string" && /^-?\d+(\.\d+)?$/.test(v)) return Number(v);
  return null;
}

// Klíče, které nesou datum/čas, ne hodnotu — heuristika je přeskakuje,
// jinak by z {date:{year:2026}, bpm:62} vytáhla 2026.
const SKIP_KEY_RE = /date|time|interval|offset|year|month|day/i;

function firstNumericLeaf(obj) {
  if (obj == null || typeof obj !== "object") return toNum(obj);
  for (const [k, v] of Object.entries(obj)) {
    if (SKIP_KEY_RE.test(k)) continue;
    const n = typeof v === "object" ? firstNumericLeaf(v) : toNum(v);
    if (n != null) return n;
  }
  return null;
}

// Najde první číselnou hodnotu pod klíčem odpovídajícím regexu,
// libovolně hluboko. Heuristika pro nepotvrzená pole.
function findNumeric(obj, re) {
  if (obj == null || typeof obj !== "object") return null;
  for (const [k, v] of Object.entries(obj)) {
    if (re.test(k) && !SKIP_KEY_RE.test(k)) {
      const n = typeof v === "object" ? (findNumeric(v, re) ?? firstNumericLeaf(v)) : toNum(v);
      if (n != null) return n;
    }
  }
  for (const [k, v] of Object.entries(obj)) {
    if (SKIP_KEY_RE.test(k)) continue;
    if (typeof v === "object") {
      const n = findNumeric(v, re);
      if (n != null) return n;
    }
  }
  return null;
}

function getByPath(obj, path) {
  return path.split(".").reduce((o, k) => (o == null ? null : o[k]), obj);
}

// Datum bodu: nejdřív civilní {year,month,day}, pak ISO string pod
// klíčem s date/time (endTime má přednost před startTime).
function findPointDate(obj) {
  const civil = (function walk(o) {
    if (o == null || typeof o !== "object") return null;
    const y = toNum(o.year), m = toNum(o.month), d = toNum(o.day);
    if (y != null && m != null && d != null) return new Date(y, m - 1, d);
    for (const v of Object.values(o)) {
      if (typeof v === "object") { const r = walk(v); if (r) return r; }
    }
    return null;
  })(obj);
  if (civil) return civil;
  for (const key of ["endTime", "startTime", "physicalTime"]) {
    const iso = (function walk(o) {
      if (o == null || typeof o !== "object") return null;
      if (typeof o[key] === "string") return o[key];
      for (const v of Object.values(o)) {
        if (typeof v === "object") { const r = walk(v); if (r) return r; }
      }
      return null;
    })(obj);
    if (iso) { const d = new Date(iso); if (!isNaN(d)) return d; }
  }
  return null;
}

function dayKey(date) {
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}`;
}

function daysAgoKey(n) {
  const d = new Date();
  d.setDate(d.getDate() - n);
  return dayKey(d);
}

// dayKey -> hodnota; neřeší pořadí z API
function parseDailySeries(points, type) {
  const byDay = {};
  for (const p of points) {
    const d = findPointDate(p);
    if (!d) continue;
    const path = VALUE_PATH[type];
    const v = path
      ? (toNum(getByPath(p, path)) ?? firstNumericLeaf(getByPath(p, path)))
      : findNumeric(p, VALUE_KEY_RE);
    if (v != null) byDay[dayKey(d)] = v;
  }
  return byDay;
}

// ----------------------------------------------------------- spánek

// Lokální čas z ISO + utcOffset ("7200s"). Když offset chybí, použije se
// časové pásmo zařízení (Europe/Prague).
function localParts(iso, offsetStr) {
  const t = new Date(iso);
  if (isNaN(t)) return null;
  const offSec = offsetStr ? toNum(String(offsetStr).replace("s", "")) : null;
  if (offSec == null) return { date: t, minutes: t.getHours() * 60 + t.getMinutes() };
  const shifted = new Date(t.getTime() + offSec * 1000);
  return { date: t, minutes: shifted.getUTCHours() * 60 + shifted.getUTCMinutes() };
}

// Hlavní spánek pro každý lokální den (den = kalendářní den endTime).
function parseSleep(points) {
  const byDay = {};
  for (const p of points) {
    const s = p.sleep;
    const sum = s?.summary;
    const endIso = s?.interval?.endTime;
    if (!sum || !endIso) continue;
    const end = new Date(endIso);
    if (isNaN(end)) continue;
    const stages = {};
    for (const st of sum.stagesSummary ?? []) stages[st.type] = toNum(st.minutes) ?? 0;

    // střed spánku v lokálních minutách, pro výpočet pravidelnosti
    const startLocal = localParts(s.interval.startTime, s.interval.startUtcOffset);
    const endLocal = localParts(endIso, s.interval.endUtcOffset);
    let midpoint = null;
    if (startLocal && endLocal) {
      let sm = startLocal.minutes, em = endLocal.minutes;
      if (em < sm) em += 1440;            // přes půlnoc
      midpoint = ((sm + em) / 2) % 1440;
    }

    const rec = {
      minutesAsleep: toNum(sum.minutesAsleep) ?? 0,
      minutesAwake: toNum(sum.minutesAwake) ?? 0,
      minutesInSleepPeriod: toNum(sum.minutesInSleepPeriod) ?? 0,
      deep: stages.DEEP ?? null,
      rem: stages.REM ?? null,
      hasStages: s.type === "STAGES" && ("DEEP" in stages || "REM" in stages),
      midpoint,
      start: s.interval?.startTime && !isNaN(new Date(s.interval.startTime)) ? new Date(s.interval.startTime) : null,
      end,
    };
    const key = dayKey(end);
    // víc sessions za den (šlofíky) -> bereme tu nejdelší (hlavní spánek)
    if (!byDay[key] || rec.minutesInSleepPeriod > byDay[key].minutesInSleepPeriod) byDay[key] = rec;
  }
  return byDay;
}

// =====================================================================
// VIRTUAL AGE
// =====================================================================

const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));

function chronologicalAge(atDate) {
  const b = new Date(BIRTH_DATE);
  if (isNaN(b)) return null;
  return (atDate.getTime() - b.getTime()) / (365.2425 * 864e5);
}

function mean(arr) {
  return arr.length ? arr.reduce((a, b) => a + b, 0) / arr.length : null;
}

function stddev(arr) {
  if (arr.length < 2) return null;
  const m = mean(arr);
  return Math.sqrt(arr.reduce((a, v) => a + (v - m) ** 2, 0) / (arr.length - 1));
}

// Hodnoty z denní řady spadající do okna N dnů
function windowValues(byDay, days) {
  const from = daysAgoKey(days);
  return Object.keys(byDay).filter(k => k >= from).sort().map(k => byDay[k]);
}

// Týdenní součet aktivity. Dělí se DÉLKOU okna pokrytého daty, ne počtem
// dnů se záznamem — den bez aktivity je nula, ne chybějící hodnota, jinak
// by 3 tréninky za měsíc vyšly jako 3 tréninky týdně.
function weeklyRate(byDay, days) {
  const from = daysAgoKey(days);
  const keys = Object.keys(byDay).filter(k => k >= from).sort();
  if (!keys.length) return { weekly: null, spanDays: 0 };
  const first = new Date(keys[0] + "T00:00:00");
  const spanDays = clamp(Math.round((Date.now() - first.getTime()) / 864e5) + 1, 7, days);
  const sum = keys.reduce((a, k) => a + byDay[k], 0);
  return { weekly: sum / (spanDays / 7), spanDays };
}

// Lineární škála kolem reference: pod referencí přidává roky, nad ní ubírá,
// saturuje na ±cap při ±100 % odchylce. Používají zóny i silový trénink.
function yearsVsReference(avg, ref, cap) {
  if (avg == null || !ref) return null;
  return -cap * clamp((avg - ref) / ref, -1, 1);
}

function vo2Reference(age, sex) {
  const table = VO2_NORMS[sex] || VO2_NORMS.M;
  const ages = Object.keys(table).map(Number).sort((a, b) => a - b);
  const a = clamp(age, ages[0], ages[ages.length - 1]);
  let lo = ages[0], hi = ages[ages.length - 1];
  for (let i = 0; i < ages.length - 1; i++) {
    if (a >= ages[i] && a <= ages[i + 1]) { lo = ages[i]; hi = ages[i + 1]; break; }
  }
  if (lo === hi) return table[lo];
  const t = (a - lo) / (hi - lo);
  return table[lo] + t * (table[hi] - table[lo]);
}

// Jedno okno = jedna sada příspěvků. `data` drží už stažené řady.
function computeContributions(data, days, age) {
  const C = AGE_CONFIG;
  const rows = [];
  const add = (key, label, window, avg, ref, years, source, fmt) =>
    rows.push({ key, label, window, avg, ref, years: years ?? 0, source, fmt });

  // 1) délka spánku
  const sleepVals = windowValues(data.sleepMinutes, days);
  if (sleepVals.length >= 3) {
    const avg = mean(sleepVals);
    const h = avg / 60;
    let y;
    if (avg < C.sleepDuration.lowMin) y = (C.sleepDuration.lowMin - avg) / 60 * C.sleepDuration.yearsPerHourBelow;
    else if (avg > C.sleepDuration.highMin) y = (avg - C.sleepDuration.highMin) / 60 * C.sleepDuration.yearsPerHourAbove;
    else y = -C.sleepDuration.bonusAtRef * (1 - Math.abs(avg - C.sleepDuration.refMin) / 90);
    add("sleepDuration", "Sleep duration", sleepVals.length, avg, C.sleepDuration.refMin,
      clamp(y, -C.sleepDuration.cap, C.sleepDuration.cap), "API", v => (v / 60).toFixed(1) + " h");
  } else add("sleepDuration", "Sleep duration", sleepVals.length, null, C.sleepDuration.refMin, 0, "neutral", v => (v / 60).toFixed(1) + " h");

  // 2) pravidelnost spánku
  const mids = windowValues(data.sleepMidpoint, days);
  // střed kolem 3:00 v cyklickém měřítku, ať 23:50 a 00:10 nejsou 24 h od sebe
  const centered = mids.map(m => ((m - 180 + 720) % 1440) - 720);
  const sd = stddev(centered);
  if (sd != null) {
    const y = (sd - C.sleepConsistency.refStdMin) / 30 * C.sleepConsistency.yearsPer30Min;
    add("sleepConsistency", "Sleep consistency", centered.length, sd, C.sleepConsistency.refStdMin,
      clamp(y, -C.sleepConsistency.cap, C.sleepConsistency.cap), "API", v => Math.round(v) + " min SD");
  } else add("sleepConsistency", "Sleep consistency", centered.length, null, C.sleepConsistency.refStdMin, 0, "neutral", v => Math.round(v) + " min SD");

  // 3) kroky
  const stepVals = windowValues(data.steps, days);
  if (stepVals.length >= 3) {
    const avg = mean(stepVals);
    let y;
    if (avg < C.steps.ref) y = (C.steps.ref - avg) / 2000 * C.steps.yearsPer2000Below;
    else y = -(Math.min(avg, C.steps.saturateAt) - C.steps.ref) / 2000 * C.steps.yearsPer2000Above;
    add("steps", "Daily steps", stepVals.length, avg, C.steps.ref,
      clamp(y, -C.steps.cap, C.steps.cap), "API", v => Math.round(v).toLocaleString("en-US"));
  } else add("steps", "Daily steps", stepVals.length, null, C.steps.ref, 0, "neutral", v => Math.round(v).toLocaleString("en-US"));

  // 4+5) minuty v zónách, přepočtené na týden
  for (const [key, label, series, cfg] of [
    ["zones13", "HR zones 1-3", data.zoneModerate, C.zones13],
    ["zones45", "HR zones 4-5", data.zoneVigorous, C.zones45],
  ]) {
    const { weekly, spanDays } = weeklyRate(series, days);
    if (weekly != null && spanDays >= 7) {
      add(key, label, spanDays, weekly, cfg.refWeeklyMin,
        yearsVsReference(weekly, cfg.refWeeklyMin, cfg.cap), "API", v => Math.round(v) + " min/wk");
    } else add(key, label, spanDays, null, cfg.refWeeklyMin, 0, "neutral", v => Math.round(v) + " min/wk");
  }

  // 6) silový trénink
  const strength = weeklyRate(data.strengthMinutes, days);
  if (strength.weekly != null && strength.spanDays >= 7) {
    add("strength", "Strength activity", strength.spanDays, strength.weekly, C.strength.refWeeklyMin,
      yearsVsReference(strength.weekly, C.strength.refWeeklyMin, C.strength.cap), "API", v => Math.round(v) + " min/wk");
  } else add("strength", "Strength activity", strength.spanDays, null, C.strength.refWeeklyMin, 0, "neutral", v => Math.round(v) + " min/wk");

  // 7) klidová tepovka
  const rhrVals = windowValues(data.rhr, days);
  if (rhrVals.length >= 3) {
    const avg = mean(rhrVals);
    const y = (avg - C.rhr.ref) / 10 * C.rhr.yearsPer10Bpm;
    add("rhr", "Resting heart rate", rhrVals.length, avg, C.rhr.ref,
      clamp(y, -C.rhr.cap, C.rhr.cap), "API", v => v.toFixed(1) + " bpm");
  } else add("rhr", "Resting heart rate", rhrVals.length, null, C.rhr.ref, 0, "neutral", v => v.toFixed(1) + " bpm");

  // 8) VO2max — poslední známá hodnota (API nebo ruční konstanta)
  const vo2 = data.vo2 ?? VO2MAX_MANUAL;
  const vo2Ref = age != null ? vo2Reference(age, SEX) : null;
  if (vo2 != null && vo2Ref != null) {
    const step = VO2_DECILE_STEP[SEX] || VO2_DECILE_STEP.M;
    const y = -((vo2 - vo2Ref) / step) * C.vo2max.yearsPerDecile;
    add("vo2max", "VO2max", 1, vo2, vo2Ref, clamp(y, -C.vo2max.cap, C.vo2max.cap),
      data.vo2 != null ? "API" : "manual", v => v.toFixed(1) + " ml/kg/min");
  } else add("vo2max", "VO2max", 0, null, vo2Ref, 0, "neutral", v => v.toFixed(1) + " ml/kg/min");

  // 9) tukuprostá hmota
  let lbm = LEAN_MASS_MANUAL_KG;
  let lbmSource = LEAN_MASS_MANUAL_KG != null ? "manual" : "neutral";
  if (data.weightKg != null && data.bodyFatPct != null) {
    lbm = data.weightKg * (1 - data.bodyFatPct / 100);
    lbmSource = "API";
  }
  const hM = HEIGHT_CM / 100;
  if (lbm != null && hM > 0) {
    const ffmi = lbm / (hM * hM);
    const ref = C.leanMass.refFFMI[SEX] ?? C.leanMass.refFFMI.M;
    const y = -clamp((ffmi - ref) / C.leanMass.unitsPerCap, -1, 1) * C.leanMass.cap;
    add("leanMass", "Lean body mass", 1, ffmi, ref, y, lbmSource, v => v.toFixed(1) + " FFMI");
  } else add("leanMass", "Lean body mass", 0, null, C.leanMass.refFFMI[SEX] ?? C.leanMass.refFFMI.M, 0, "neutral", v => v.toFixed(1) + " FFMI");

  // Překryv: RHR a zóny sdílejí kardiovaskulární signál s VO2max
  const hasVo2 = rows.find(r => r.key === "vo2max").source !== "neutral";
  if (hasVo2) {
    for (const r of rows) {
      if (r.key === "rhr") { r.years *= C.overlap.rhrWhenVo2; r.overlap = C.overlap.rhrWhenVo2; }
      if (r.key === "zones13" || r.key === "zones45") { r.years *= C.overlap.zonesWhenVo2; r.overlap = C.overlap.zonesWhenVo2; }
    }
  }

  return rows;
}

// Z metrik, které přidávají roky, udělá konkrétní kroky s čísly.
// Pořadí = podle toho, kolik let daná metrika stojí.
function buildRecommendations(rows) {
  const by = (k) => rows.find(r => r.key === k);
  const out = [];
  const gap = (r) => (r.avg != null && r.ref != null) ? r.ref - r.avg : null;

  const tips = {
    zones45: (r) => {
      const g = Math.round(gap(r));
      return g > 0 ? `Add ${g} min/wk of hard cardio (2× ${Math.ceil(g / 2)} min intervals)` : null;
    },
    zones13: (r) => {
      const g = Math.round(gap(r));
      return g > 0 ? `Add ${g} min/wk brisk walking or easy zone-2 cardio` : null;
    },
    steps: (r) => {
      const g = Math.round(gap(r) / 100) * 100;
      return g > 0 ? `Walk ${g.toLocaleString("en-US")} more steps a day (~${Math.round(g / 110)} min)` : null;
    },
    strength: (r) => {
      const g = Math.round(gap(r));
      return g > 0 ? `Add ${g} min/wk of strength work` : null;
    },
    sleepDuration: (r) => {
      if (r.avg == null) return null;
      if (r.avg < AGE_CONFIG.sleepDuration.lowMin) return `Sleep ${Math.round(AGE_CONFIG.sleepDuration.refMin - r.avg)} min longer per night`;
      if (r.avg > AGE_CONFIG.sleepDuration.highMin) return `Trim sleep toward ${(AGE_CONFIG.sleepDuration.refMin / 60).toFixed(1)} h — over 9 h scores worse`;
      return null;
    },
    sleepConsistency: (r) => r.avg != null && r.avg > AGE_CONFIG.sleepConsistency.refStdMin
      ? `Keep bedtime within ±1 h — midpoint now varies ±${Math.round(r.avg)} min` : null,
    rhr: (r) => r.avg != null && r.avg > AGE_CONFIG.rhr.ref
      ? `Resting HR ${r.avg.toFixed(0)} vs ${AGE_CONFIG.rhr.ref} — zone-2 volume lowers it` : null,
    vo2max: () => null,
    leanMass: () => null,
  };

  for (const r of [...rows].filter(r => r.years > 0.05).sort((a, b) => b.years - a.years)) {
    const tip = tips[r.key]?.(r);
    if (tip) out.push({ text: tip, years: r.years });
    if (out.length >= 3) break;
  }

  // Chybějící metriky nejsou "špatné", ale stojí za odemčení
  const vo2 = by("vo2max"), lbm = by("leanMass");
  if (vo2 && vo2.source === "neutral") out.push({ text: "Set VO2MAX_MANUAL to unlock cardio fitness", years: null });
  else if (lbm && lbm.source === "neutral") out.push({ text: "Set LEAN_MASS_MANUAL_KG to unlock the 9th metric", years: null });

  return out.slice(0, 4);
}

function printDiagnostics(rows, label) {
  dbg(`\n--- Virtual Age: ${label} ---`);
  dbg("metric              window  avg            reference      years   source");
  for (const r of rows) {
    const avg = r.avg != null && r.fmt ? r.fmt(r.avg) : (r.avg != null ? String(Math.round(r.avg)) : "—");
    const ref = r.ref != null ? (r.fmt ? r.fmt(r.ref) : String(r.ref)) : "—";
    const y = (r.years >= 0 ? "+" : "") + r.years.toFixed(2);
    dbg(`${r.label.padEnd(20)}${String(r.window).padEnd(8)}${avg.padEnd(15)}${ref.padEnd(15)}${y.padEnd(8)}${r.source}${r.overlap ? ` (×${r.overlap} overlap)` : ""}`);
  }
}

async function buildVirtualAge(token) {
  const now = new Date();
  const age = chronologicalAge(now);
  const data = {
    sleepMinutes: {}, sleepMidpoint: {}, steps: {},
    zoneModerate: {}, zoneVigorous: {}, strengthMinutes: {},
    rhr: {}, vo2: null, weightKg: null, bodyFatPct: null,
  };
  const failures = [];

  // --- spánek (délka + střed) --------------------------------------
  try {
    const since = new Date(Date.now() - WINDOW_DAYS * 864e5).toISOString().replace(/\.\d{3}Z$/, "Z");
    const pts = await fetchDataPoints(token, T.sleep, `sleep.interval.end_time >= "${since}"`, 14);
    const byDay = parseSleep(pts);
    for (const [k, v] of Object.entries(byDay)) {
      data.sleepMinutes[k] = v.minutesAsleep;
      if (v.midpoint != null) data.sleepMidpoint[k] = v.midpoint;
    }
  } catch (e) { failures.push("sleep"); dbg("VA/sleep:", String(e)); }

  // --- kroky (denní agregace) --------------------------------------
  try {
    const pts = await fetchDailyRollUp(token, T.steps, WINDOW_DAYS);
    for (const p of pts) {
      const d = p.civilStartTime?.date;
      const v = toNum(p.steps?.countSum);
      if (d && v != null) data.steps[dayKey(new Date(d.year, d.month - 1, d.day))] = v;
    }
  } catch (e) { failures.push("steps"); dbg("VA/steps:", String(e)); }

  // --- zóny: středně vs. intenzivně --------------------------------
  // LIGHT se nepočítá — je to celodenní klidové pásmo (i 15 h/den), ne pohyb.
  try {
    const pts = await fetchDailyRollUp(token, T.zones, WINDOW_DAYS);
    for (const p of pts) {
      const d = p.civilStartTime?.date;
      if (!d) continue;
      const k = dayKey(new Date(d.year, d.month - 1, d.day));
      let mod = 0, vig = 0;
      for (const z of p.timeInHeartRateZone?.timeInHeartRateZones ?? []) {
        const min = (toNum(String(z.duration).replace("s", "")) ?? 0) / 60;
        if (z.heartRateZone === "MODERATE") mod += min;
        else if (z.heartRateZone === "VIGOROUS" || z.heartRateZone === "PEAK") vig += min;
      }
      data.zoneModerate[k] = mod;
      data.zoneVigorous[k] = vig;
    }
  } catch (e) {
    dbg("VA/zones primární selhaly, zkouším fallback:", String(e));
    try {
      const pts = await fetchDailyRollUp(token, T.zonesFallback, WINDOW_DAYS);
      for (const p of pts) {
        const d = p.civilStartTime?.date;
        if (!d) continue;
        const k = dayKey(new Date(d.year, d.month - 1, d.day));
        const z = p.activeZoneMinutes ?? {};
        // Fitbit počítá intenzivní minuty dvojnásobně → dělíme dvěma
        data.zoneModerate[k] = toNum(z.sumInFatBurnHeartZone) ?? 0;
        data.zoneVigorous[k] = ((toNum(z.sumInCardioHeartZone) ?? 0) + (toNum(z.sumInPeakHeartZone) ?? 0)) / 2;
      }
    } catch (e2) { failures.push("zones"); dbg("VA/zones fallback:", String(e2)); }
  }

  // --- silový trénink z cvičení ------------------------------------
  try {
    // exercise nepodporuje ?filter= (INVALID_DATA_POINT_FILTER_DATA_TYPE_MEMBER),
    // takže se stahuje bez filtru a okno se ořízne až tady
    const cutoff = daysAgoKey(WINDOW_DAYS);
    const pts = await fetchDataPoints(token, T.exercise, null, 14);
    if (pts.length) dbg("RAW exercise dataPoint:\n" + JSON.stringify(pts[0], null, 2).slice(0, 900));
    for (const p of pts) {
      const e = p.exercise;
      const startIso = e?.interval?.startTime;
      if (!startIso) continue;
      const k = dayKey(new Date(startIso));
      if (k < cutoff) continue;
      if (!(k in data.strengthMinutes)) data.strengthMinutes[k] = 0;
      const label = `${e.exerciseType ?? ""} ${e.displayName ?? ""}`;
      if (!STRENGTH_RE.test(label)) continue;
      const sec = toNum(String(e.activeDuration ?? "").replace("s", ""));
      const mins = sec != null ? sec / 60
        : (new Date(e.interval.endTime) - new Date(startIso)) / 60000;
      if (isFinite(mins)) data.strengthMinutes[k] += Math.min(mins, MAX_SESSION_MIN);
    }
  } catch (e) { failures.push("exercise"); dbg("VA/exercise:", String(e)); }

  // --- klidová tepovka ---------------------------------------------
  try {
    const pts = await fetchDataPoints(token, T.rhr, null, 6);
    if (pts.length) dbg("RAW " + T.rhr + " dataPoint:\n" + JSON.stringify(pts[0], null, 2));
    data.rhr = parseDailySeries(pts, T.rhr);
  } catch (e) { failures.push("rhr"); dbg("VA/rhr:", String(e)); }

  // --- VO2max: zkusit všechna kandidátní ID ------------------------
  for (const type of DATA_TYPE_VO2) {
    try {
      const pts = await fetchDataPoints(token, type, null, 2);
      if (!pts.length) { dbg(`VA/VO2: ${type} → 200, ale žádná data`); continue; }
      dbg(`VA/VO2: ${type} → 200 S DATY, použij ho v DATA_TYPE_VO2`);
      dbg("RAW " + type + ":\n" + JSON.stringify(pts[0], null, 2).slice(0, 600));
      const series = parseDailySeries(pts, type);
      const keys = Object.keys(series).sort();
      if (keys.length) { data.vo2 = series[keys[keys.length - 1]]; break; }
    } catch (e) { dbg(`VA/VO2: ${type} nedostupné (${String(e).slice(0, 60)})`); }
  }

  // --- váha a tělesný tuk ------------------------------------------
  try {
    const pts = await fetchDataPoints(token, T.weight, null, 2);
    const series = parseDailySeries(pts, T.weight);
    const keys = Object.keys(series).sort();
    if (keys.length) data.weightKg = series[keys[keys.length - 1]] / 1000; // gramy → kg
  } catch (e) { dbg("VA/weight:", String(e)); }
  try {
    const pts = await fetchDataPoints(token, T.bodyFat, null, 2);
    if (pts.length) {
      dbg("RAW body-fat:\n" + JSON.stringify(pts[0], null, 2).slice(0, 500));
      const series = parseDailySeries(pts, T.bodyFat);
      const keys = Object.keys(series).sort();
      if (keys.length) data.bodyFatPct = series[keys[keys.length - 1]];
    }
  } catch (e) { dbg("VA/bodyFat:", String(e)); }

  // --- výpočet ------------------------------------------------------
  const rowsLong = computeContributions(data, WINDOW_DAYS, age);
  const rowsShort = computeContributions(data, PACE_WINDOW_DAYS, age);
  printDiagnostics(rowsLong, `${WINDOW_DAYS}denní okno`);

  const sumLong = rowsLong.reduce((a, r) => a + r.years, 0);
  const sumShort = rowsShort.reduce((a, r) => a + r.years, 0);
  const used = rowsLong.filter(r => r.source !== "neutral").length;
  const daysAvailable = Math.max(
    Object.keys(data.sleepMinutes).length,
    Object.keys(data.steps).length,
    Object.keys(data.rhr).length);

  const pace = sumShort - sumLong;
  const paceDir = Math.abs(pace) < 0.3 ? "stable" : (pace < 0 ? "improving" : "worsening");

  dbg(`\nchronologický věk: ${age?.toFixed(1)} | součet příspěvků: ${sumLong >= 0 ? "+" : ""}${sumLong.toFixed(2)} y`);
  dbg(`Virtual Age: ${(age + sumLong).toFixed(1)} | metrik s daty: ${used}/9 | dnů dat: ${daysAvailable}`);
  dbg(`Pace of Aging: 30d ${sumShort >= 0 ? "+" : ""}${sumShort.toFixed(2)} − 180d ${sumLong >= 0 ? "+" : ""}${sumLong.toFixed(2)} = ${pace >= 0 ? "+" : ""}${pace.toFixed(2)} → ${paceDir}`);
  if (failures.length) dbg("nedostupné: " + failures.join(", "));

  // co skóre nejvíc táhne — pro rozpis ve velkém widgetu
  const drivers = rowsLong
    .filter(r => Math.abs(r.years) >= 0.05)
    .sort((a, b) => Math.abs(b.years) - Math.abs(a.years))
    .slice(0, 4)
    .map(r => ({ label: r.label, years: r.years, avg: r.avg != null && r.fmt ? r.fmt(r.avg) : null }));

  // celý rozpis pro velkou variantu widgetu
  const metrics = rowsLong.map(r => ({
    key: r.key, label: r.label, years: r.years, source: r.source,
    value: r.avg != null && r.fmt ? r.fmt(r.avg) : null,
    ref: r.ref != null && r.fmt ? r.fmt(r.ref) : (r.ref != null ? String(r.ref) : null),
  }));

  return {
    computedAt: new Date().toISOString(),
    chronoAge: age,
    drivers,
    metrics,
    recommendations: buildRecommendations(rowsLong),
    virtualAge: age != null ? age + sumLong : null,
    delta: sumLong,
    pace, paceDir,
    metricsUsed: used, metricsTotal: 9,
    daysAvailable,
    calibrating: daysAvailable < WINDOW_MIN_DAYS,
  };
}


// -------------------------------------------------------------- cache

function cachePath(file) {
  const fm = FileManager.local();
  return fm.joinPath(fm.documentsDirectory(), file);
}

function saveCache(file, vm) {
  try { FileManager.local().writeString(cachePath(file), JSON.stringify(vm)); }
  catch (e) { dbg("cache write selhal:", String(e)); }
}

function loadCache(file) {
  try {
    const fm = FileManager.local();
    if (!fm.fileExists(cachePath(file))) return null;
    return JSON.parse(fm.readString(cachePath(file)));
  } catch (e) { return null; }
}

// Virtual Age se hýbe pomalu — přepočítává se nejvýš jednou za VIRTUAL_AGE_TTL_H,
// jinak by každý refresh widgetu stahoval 180 dnů dat.
async function getVirtualAge() {
  const cached = loadCache(AGE_CACHE_FILE);
  if (cached?.computedAt && !cached.stale) {
    const ageH = (Date.now() - new Date(cached.computedAt).getTime()) / 3600e3;
    if (ageH < VIRTUAL_AGE_TTL_H) {
      dbg(`Virtual Age z cache (stará ${ageH.toFixed(1)} h)`);
      return cached;
    }
  }
  try {
    const token = await getAccessToken();
    const fresh = await buildVirtualAge(token);
    saveCache(AGE_CACHE_FILE, fresh);
    return fresh;
  } catch (e) {
    dbg("Virtual Age selhal:", String(e));
    if (cached) return { ...cached, stale: true };
    throw e;
  }
}

// ------------------------------------------------------------- vzhled

const UI = {
  bgTop: "#0b0f16", bgBottom: "#151d2c",
  text: "#f2f5f9", dim: "#8b93a1", faint: "#525a68",
  divider: "#1e2634",
  younger: "#30d158", older: "#ff9f0a",
};

function nightGradient() {
  const g = new LinearGradient();
  g.colors = [new Color(UI.bgTop), new Color(UI.bgBottom)];
  g.locations = [0, 1];
  g.startPoint = new Point(0, 0);
  g.endPoint = new Point(0, 1);
  return g;
}

function txt(stack, text, font, colorCss) {
  const t = stack.addText(text);
  t.font = font;
  t.textColor = new Color(colorCss);
  return t;
}

const CONTENT_W = 306; // šířka širokého widgetu minus vodorovné odsazení

// Řádek rozpisu: název metriky, sloupec rostoucí od středu, roky.
// Doleva zeleně = ubírá roky, doprava oranžově = přidává.
function addDriverRow(w, d, maxAbs) {
  const row = w.addStack();
  row.layoutHorizontally();
  row.centerAlignContent();

  const name = row.addStack();
  name.layoutHorizontally();
  name.size = new Size(108, 14);
  const t = txt(name, d.label, Font.systemFont(10), UI.dim);
  t.lineLimit = 1;
  t.minimumScaleFactor = 0.8;

  const half = 56;
  const younger = d.years < 0;
  const len = Math.max(3, Math.round(half * Math.abs(d.years) / maxAbs));
  const track = row.addStack();
  track.layoutHorizontally();
  track.size = new Size(half * 2 + 2, 7);
  track.addSpacer(younger ? half - len : half);
  const fill = track.addStack();
  fill.size = new Size(len, 7);
  fill.backgroundColor = new Color(younger ? UI.younger : UI.older);
  fill.cornerRadius = 2;
  track.addSpacer();

  row.addSpacer();
  const val = row.addStack();
  val.layoutHorizontally();
  val.addSpacer();
  txt(val, `${d.years >= 0 ? "+" : "−"}${Math.abs(d.years).toFixed(2)}y`,
    Font.mediumSystemFont(10), younger ? UI.younger : UI.older);
}

function buildWidget(va) {
  const w = new ListWidget();
  w.backgroundGradient = nightGradient();
  w.setPadding(13, 16, 11, 16);
  // 180 dnů dat se stejně přepočítá až po VIRTUAL_AGE_TTL_H
  w.refreshAfterDate = new Date(Date.now() + 60 * 60 * 1000);

  const head = w.addStack();
  head.layoutHorizontally();
  txt(head, "VIRTUAL AGE", Font.semiboldSystemFont(10), UI.dim);
  head.addSpacer();
  txt(head, `${va.metricsUsed}/${va.metricsTotal} metrics`, Font.systemFont(9), UI.faint);

  w.addSpacer(2);

  // velké číslo + delta vlevo, Pace of Aging vpravo
  const row = w.addStack();
  row.layoutHorizontally();
  row.bottomAlignContent();
  const younger = va.delta < 0;
  const big = txt(row, va.virtualAge != null ? va.virtualAge.toFixed(1) : "—",
    Font.heavySystemFont(34), UI.text);
  big.lineLimit = 1;
  big.minimumScaleFactor = 0.7;
  row.addSpacer(7);
  const dl = row.addStack();
  dl.layoutVertically();
  dl.addSpacer();
  txt(dl, `${va.delta >= 0 ? "+" : "−"}${Math.abs(va.delta).toFixed(1)}y`,
    Font.semiboldSystemFont(15), younger ? UI.younger : UI.older);
  dl.addSpacer(5);
  row.addSpacer();
  const pace = row.addStack();
  pace.layoutVertically();
  pace.addSpacer();
  const paceLine = pace.addStack();
  paceLine.layoutHorizontally();
  paceLine.addSpacer();
  const arrow = va.paceDir === "improving" ? "↓" : va.paceDir === "worsening" ? "↑" : "→";
  const paceColor = va.paceDir === "improving" ? UI.younger : va.paceDir === "worsening" ? UI.older : UI.dim;
  txt(paceLine, arrow, Font.boldSystemFont(14), paceColor);
  txt(paceLine, " " + va.paceDir, Font.mediumSystemFont(11), paceColor);
  pace.addSpacer(6);

  w.addSpacer(1);
  const df = new DateFormatter();
  df.dateFormat = "HH:mm";
  const when = df.string(new Date(va.computedAt));
  const ctx = va.calibrating
    ? `calibrating · ${va.daysAvailable}d of data (need ${WINDOW_MIN_DAYS})`
    : `vs chronological ${va.chronoAge.toFixed(1)} · ${va.daysAvailable}d window`;
  const ctxLine = w.addStack();
  ctxLine.layoutHorizontally();
  txt(ctxLine, ctx, Font.systemFont(9), UI.faint);
  txt(ctxLine, va.stale ? `  ·  ⚠︎ offline ${when}` : `  ·  ${when}`,
    Font.systemFont(9), va.stale ? "#ff9f0a" : UI.faint);

  // rozpis: co skóre nejvíc táhne (na šířku se vejdou 3 řádky)
  const drivers = (va.drivers ?? []).slice(0, 3);
  if (drivers.length) {
    w.addSpacer(7);
    const div = w.addStack();
    div.size = new Size(CONTENT_W, 1);
    div.backgroundColor = new Color(UI.divider);
    w.addSpacer(6);
    const maxAbs = Math.max(...drivers.map(d => Math.abs(d.years)), 0.5);
    drivers.forEach((d, i) => {
      if (i) w.addSpacer(4);
      addDriverRow(w, d, maxAbs);
    });
  }

  w.addSpacer();

  return w;
}

function buildErrorWidget(message) {
  const w = new ListWidget();
  w.backgroundGradient = nightGradient();
  w.setPadding(13, 16, 11, 16);
  const t = w.addText("⚠️ Virtual Age — error");
  t.font = Font.mediumSystemFont(12);
  t.textColor = new Color("#ff9f0a");
  w.addSpacer(4);
  const m = w.addText(message);
  m.font = Font.systemFont(10);
  m.textColor = new Color(UI.text);
  m.minimumScaleFactor = 0.5;
  return w;
}

// ---------------------------------------------------------------- main

let widget;
try {
  widget = buildWidget(await getVirtualAge());
} catch (e) {
  widget = buildErrorWidget(String(e.message || e));
}

if (config.runsInWidget) Script.setWidget(widget);
else await widget.presentMedium();
Script.complete();
```

### `widget-age-large.js` — Virtual Age (large)

```js
// =====================================================================
// Fitbit Air — Virtual Age DETAIL (Scriptable, velký widget)
// =====================================================================
// DISCLAIMER: "Virtual Age" is a DIRECTIONAL ESTIMATE built from behaviour
// data, not a validated biological-age measurement. It has not been
// clinically validated, it is not a diagnosis, and the year values are a
// rough translation of epidemiological associations — not a prediction of
// your lifespan. Treat movements in the number (Pace of Aging) as more
// meaningful than the number itself.
//
// ---------------------------------------------------------------------
// TUNING — everything lives in one place: AGE_CONFIG (below the manual
// constants). Each metric has a `ref` (the healthy-behaviour break-even
// anchor, NOT a population average), a slope in years-per-deviation, and
// a `cap` limiting how many years that single metric may add or remove.
// Sources are cited in a comment next to each value. Change a number
// there and the whole model follows — nothing is hardcoded elsewhere.
//
// READING THE DIAGNOSTIC TABLE — run the script manually (▶) and the
// console prints one row per metric:
//     metric | window | avg value | reference | years | source
//   · window = how many days of data actually existed (target 180)
//   · years  = signed contribution; negative means "younger"
//   · source = API / manual (your constant) / neutral (no data → 0 years)
// Below the table: chronological age, summed contributions, Virtual Age,
// and the Pace of Aging (30-day contributions minus 180-day).
//
// FIRST RUN — the console also dumps one raw dataPoint per type. If a
// metric shows "neutral" but you know the data exists, look at that dump
// and put the correct dotted path into VALUE_PATH.
//
// Readiness + spánek žijí v samostatném skriptu widget-readiness.js;
// Velká varianta: všech 9 metrik i s referencemi a konkrétní doporučení.
// Kratší široká varianta je widget-age.js — obě sdílejí stejnou 6h cache,
// takže na telefonu můžeš mít obě a data se stáhnou jen jednou.
// =====================================================================

const CLIENT_ID = "TVUJ_CLIENT_ID.apps.googleusercontent.com";
const CLIENT_SECRET = "TVUJ_CLIENT_SECRET";
const REFRESH_TOKEN = "TVUJ_REFRESH_TOKEN";

// ------------------------------------------------- osobní konstanty
const BIRTH_DATE = "1990-01-01";   // YYYY-MM-DD
const SEX = "M";                   // "M" | "F"
const HEIGHT_CM = 180;             // pro index tukuprosté hmoty

// Volitelné ruční hodnoty — API je pro tento účet nevrací.
// null = metrika se bere jako neutrální (0 let), stejně jako to dělá
// WHOOP s chybějící tukuprostou hmotou.
const VO2MAX_MANUAL = null;        // např. 45 (ml/kg/min)
const LEAN_MASS_MANUAL_KG = null;  // např. 62 (kg tukuprosté hmoty)

// ----------------------------------------------------- API konstanty
// POZOR: ID datových typů jsou s POMLČKAMI. camelCase varianty vrací
// 400 "Invalid data type ID" — to není chybějící oprávnění, jen jiný zápis.
const API = "https://health.googleapis.com/v4/users/me/dataTypes";
const T = {
  sleep: "sleep",
  rhr: "daily-resting-heart-rate",
  hrv: "daily-heart-rate-variability",
  steps: "steps",
  zones: "time-in-heart-rate-zone",   // fallback: active-zone-minutes
  zonesFallback: "active-zone-minutes",
  exercise: "exercise",
  weight: "weight",
  bodyFat: "body-fat",
};
// VO2max: přesné ID nepotvrzeno, zkouší se v tomto pořadí. Až zjistíš
// z konzole, které vrací data, nech tady jen to jedno.
const DATA_TYPE_VO2 = ["vo2-max", "daily-vo2-max", "run-vo2-max"];

// Cesty k hodnotám uvnitř dataPointu. null = hledá rekurzivní heuristika.
const VALUE_PATH = {
  "daily-resting-heart-rate": "dailyRestingHeartRate.beatsPerMinute",
  "daily-heart-rate-variability": "dailyHeartRateVariability.averageHeartRateVariabilityMilliseconds",
  "weight": "weight.weightGrams",
  "body-fat": null,
  "vo2-max": null,
  "daily-vo2-max": null,
  "run-vo2-max": null,
};

// Které aktivity se počítají jako silový trénink. Fitbit generické posilování
// loguje jako WORKOUT / "Workout", proto je "workout" v seznamu — pokud
// chodíš na "Workout" i běhat na pásu, vyhoď ho odsud.
const STRENGTH_RE = /weight|strength|crossfit|pilates|yoga|functional|workout/i;

// Zapomenutý časovač umí vyrobit "cvičení" dlouhé 44 hodin — jedna
// taková položka jinak rozhodí celý týdenní průměr.
const MAX_SESSION_MIN = 240;

const AGE_CACHE_FILE = "fitbit-air-virtualage-cache.json";
// Klíče, pod kterými heuristika hledá číselnou hodnotu, když VALUE_PATH chybí.
const VALUE_KEY_RE = /bpm|heartRate|rmssd|milli|value|percent|grams|kg/i;

const WINDOW_DAYS = 180;      // cílové okno
const WINDOW_MIN_DAYS = 14;   // pod tím je celé skóre "calibrating"
const PACE_WINDOW_DAYS = 30;  // krátké okno pro Pace of Aging
const VIRTUAL_AGE_TTL_H = 6;  // jak často se přepočítává (hodiny)

// =====================================================================
// AGE_CONFIG — jediné místo pro ladění modelu
// =====================================================================
const AGE_CONFIG = {
  // Klidová tepová frekvence: +10 bpm nad referencí ≈ +1 rok
  // (meta-analýza všech příčin úmrtnosti, doi:10.1503/cmaj.150535)
  rhr: { ref: 60, yearsPer10Bpm: 1.0, cap: 2.5 },

  // Délka spánku: U-křivka úmrtnosti (Cappuccio et al., Sleep 2010,
  // doi:10.1093/sleep/33.5.585). Trest pod 7 h i nad 9 h, malý bonus u 7,5 h.
  sleepDuration: {
    refMin: 450, lowMin: 420, highMin: 540,
    yearsPerHourBelow: 0.75, yearsPerHourAbove: 0.5,
    bonusAtRef: 0.25, cap: 2,
  },

  // Pravidelnost spánku: směrodatná odchylka středu spánku. Nepravidelnost
  // je nezávislý rizikový faktor (Windred et al., Sleep 2024, doi:10.1093/sleep/zsad253).
  sleepConsistency: { refStdMin: 60, yearsPer30Min: 0.4, cap: 1.5 },

  // Kroky: dávka-odpověď s nasycením kolem 8–12 tis. (Paluch et al.,
  // Lancet Public Health 2022, doi:10.1016/S2468-2667(21)00302-9)
  steps: { ref: 8000, yearsPer2000Below: 0.6, yearsPer2000Above: 0.3, saturateAt: 12000, cap: 2 },

  // Pohyb podle zón: doporučení WHO 2020 (150 min středně / 75 min intenzivně týdně)
  zones13: { refWeeklyMin: 150, cap: 1.5 },
  zones45: { refWeeklyMin: 75, cap: 1.5 },

  // Silový trénink 2× týdně ≈ 60 min (WHO 2020; Momma et al., BJSM 2022,
  // doi:10.1136/bjsports-2021-105061)
  strength: { refWeeklyMin: 60, cap: 1 },

  // VO2max — nejsilnější jednotlivý prediktor, proto nejvyšší strop.
  // Referenční 50. percentil dle věku a pohlaví (ACSM/Cooper Institute normy).
  vo2max: { yearsPerDecile: 0.8, cap: 3 },

  // Tukuprostá hmota: index FFMI = LBM / výška². Referenční hodnoty
  // Schutz et al., Int J Obes 2002 (doi:10.1038/sj.ijo.0801870).
  leanMass: { refFFMI: { M: 19, F: 15 }, unitsPerCap: 3, cap: 1 },

  // Metriky se překrývají — RHR i zóny nesou stejný kardiovaskulární signál
  // jako VO2max. Když je VO2max k dispozici, jejich váhu srazíme, ať se
  // stejná informace nezapočítá třikrát. Hrubá náhrada za strukturní
  // modelování, které používá WHOOP.
  overlap: { rhrWhenVo2: 0.7, zonesWhenVo2: 0.8 },
};

// VO2max 50. percentil (ml/kg/min) podle věku a pohlaví + krok na decil.
// Zdroj: ACSM's Guidelines for Exercise Testing and Prescription / Cooper norms.
const VO2_NORMS = {
  M: { 20: 45, 30: 43, 40: 40, 50: 36, 60: 32, 70: 28 },
  F: { 20: 38, 30: 36, 40: 33, 50: 30, 60: 27, 70: 24 },
};
const VO2_DECILE_STEP = { M: 3.5, F: 3.0 };

function dbg(...args) {
  if (!config.runsInWidget) console.log(args.map(a => typeof a === "string" ? a : JSON.stringify(a)).join(" "));
}

// ---------------------------------------------------------------- OAuth

async function getAccessToken() {
  const req = new Request("https://oauth2.googleapis.com/token");
  req.method = "POST";
  req.headers = { "Content-Type": "application/x-www-form-urlencoded" };
  req.body = [
    `client_id=${encodeURIComponent(CLIENT_ID)}`,
    `client_secret=${encodeURIComponent(CLIENT_SECRET)}`,
    `refresh_token=${encodeURIComponent(REFRESH_TOKEN)}`,
    `grant_type=refresh_token`,
  ].join("&");
  const res = await req.loadJSON();
  if (!res.access_token) throw new Error("Token: " + (res.error_description || res.error || "unknown"));
  return res.access_token;
}

// ------------------------------------------------------------ API fetch

async function fetchDataPoints(token, type, filter, maxPages) {
  const points = [];
  let pageToken = null;
  // sleep/exercise mají tvrdý strop 25 bodů na stránku a první stránky
  // umí být prázdné s nextPageToken, proto se stránkuje víckrát
  for (let page = 0; page < (maxPages ?? 12); page++) {
    let url = `${API}/${type}/dataPoints?pageSize=1000`;
    if (filter) url += "&filter=" + encodeURIComponent(filter);
    if (pageToken) url += "&pageToken=" + encodeURIComponent(pageToken);
    const req = new Request(url);
    req.headers = { "Authorization": "Bearer " + token, "Accept": "application/json" };
    const res = await req.loadJSON();
    if (res.error) throw new Error(`${type}: ${res.error.message || res.error.status}`);
    points.push(...(res.dataPoints ?? []));
    pageToken = res.nextPageToken;
    if (!pageToken) break;
  }
  return points;
}

// Denní agregace. Rozsah je omezený (~58 dnů), proto se okno krájí na kusy.
const ROLLUP_CHUNK_DAYS = 45;

function civilDate(d) {
  return { year: d.getFullYear(), month: d.getMonth() + 1, day: d.getDate() };
}

async function fetchDailyRollUp(token, type, days) {
  const out = [];
  const end = new Date();
  end.setHours(0, 0, 0, 0);
  end.setDate(end.getDate() + 1); // konec je exkluzivní → dnešek se vejde
  let remaining = days;
  while (remaining > 0) {
    const chunk = Math.min(ROLLUP_CHUNK_DAYS, remaining);
    const start = new Date(end);
    start.setDate(start.getDate() - chunk);
    const req = new Request(`${API}/${type}/dataPoints:dailyRollUp`);
    req.method = "POST";
    req.headers = { "Authorization": "Bearer " + token, "Content-Type": "application/json" };
    req.body = JSON.stringify({
      range: { start: { date: civilDate(start) }, end: { date: civilDate(end) } },
      windowSizeDays: 1,
    });
    const res = await req.loadJSON();
    if (res.error) throw new Error(`${type} rollUp: ${res.error.message || res.error.status}`);
    out.push(...(res.rollupDataPoints ?? []));
    end.setDate(end.getDate() - chunk);
    remaining -= chunk;
  }
  return out;
}

// -------------------------------------------- hodnoty a datumy z bodů

function toNum(v) {
  if (typeof v === "number" && isFinite(v)) return v;
  if (typeof v === "string" && /^-?\d+(\.\d+)?$/.test(v)) return Number(v);
  return null;
}

// Klíče, které nesou datum/čas, ne hodnotu — heuristika je přeskakuje,
// jinak by z {date:{year:2026}, bpm:62} vytáhla 2026.
const SKIP_KEY_RE = /date|time|interval|offset|year|month|day/i;

function firstNumericLeaf(obj) {
  if (obj == null || typeof obj !== "object") return toNum(obj);
  for (const [k, v] of Object.entries(obj)) {
    if (SKIP_KEY_RE.test(k)) continue;
    const n = typeof v === "object" ? firstNumericLeaf(v) : toNum(v);
    if (n != null) return n;
  }
  return null;
}

// Najde první číselnou hodnotu pod klíčem odpovídajícím regexu,
// libovolně hluboko. Heuristika pro nepotvrzená pole.
function findNumeric(obj, re) {
  if (obj == null || typeof obj !== "object") return null;
  for (const [k, v] of Object.entries(obj)) {
    if (re.test(k) && !SKIP_KEY_RE.test(k)) {
      const n = typeof v === "object" ? (findNumeric(v, re) ?? firstNumericLeaf(v)) : toNum(v);
      if (n != null) return n;
    }
  }
  for (const [k, v] of Object.entries(obj)) {
    if (SKIP_KEY_RE.test(k)) continue;
    if (typeof v === "object") {
      const n = findNumeric(v, re);
      if (n != null) return n;
    }
  }
  return null;
}

function getByPath(obj, path) {
  return path.split(".").reduce((o, k) => (o == null ? null : o[k]), obj);
}

// Datum bodu: nejdřív civilní {year,month,day}, pak ISO string pod
// klíčem s date/time (endTime má přednost před startTime).
function findPointDate(obj) {
  const civil = (function walk(o) {
    if (o == null || typeof o !== "object") return null;
    const y = toNum(o.year), m = toNum(o.month), d = toNum(o.day);
    if (y != null && m != null && d != null) return new Date(y, m - 1, d);
    for (const v of Object.values(o)) {
      if (typeof v === "object") { const r = walk(v); if (r) return r; }
    }
    return null;
  })(obj);
  if (civil) return civil;
  for (const key of ["endTime", "startTime", "physicalTime"]) {
    const iso = (function walk(o) {
      if (o == null || typeof o !== "object") return null;
      if (typeof o[key] === "string") return o[key];
      for (const v of Object.values(o)) {
        if (typeof v === "object") { const r = walk(v); if (r) return r; }
      }
      return null;
    })(obj);
    if (iso) { const d = new Date(iso); if (!isNaN(d)) return d; }
  }
  return null;
}

function dayKey(date) {
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}`;
}

function daysAgoKey(n) {
  const d = new Date();
  d.setDate(d.getDate() - n);
  return dayKey(d);
}

// dayKey -> hodnota; neřeší pořadí z API
function parseDailySeries(points, type) {
  const byDay = {};
  for (const p of points) {
    const d = findPointDate(p);
    if (!d) continue;
    const path = VALUE_PATH[type];
    const v = path
      ? (toNum(getByPath(p, path)) ?? firstNumericLeaf(getByPath(p, path)))
      : findNumeric(p, VALUE_KEY_RE);
    if (v != null) byDay[dayKey(d)] = v;
  }
  return byDay;
}

// ----------------------------------------------------------- spánek

// Lokální čas z ISO + utcOffset ("7200s"). Když offset chybí, použije se
// časové pásmo zařízení (Europe/Prague).
function localParts(iso, offsetStr) {
  const t = new Date(iso);
  if (isNaN(t)) return null;
  const offSec = offsetStr ? toNum(String(offsetStr).replace("s", "")) : null;
  if (offSec == null) return { date: t, minutes: t.getHours() * 60 + t.getMinutes() };
  const shifted = new Date(t.getTime() + offSec * 1000);
  return { date: t, minutes: shifted.getUTCHours() * 60 + shifted.getUTCMinutes() };
}

// Hlavní spánek pro každý lokální den (den = kalendářní den endTime).
function parseSleep(points) {
  const byDay = {};
  for (const p of points) {
    const s = p.sleep;
    const sum = s?.summary;
    const endIso = s?.interval?.endTime;
    if (!sum || !endIso) continue;
    const end = new Date(endIso);
    if (isNaN(end)) continue;
    const stages = {};
    for (const st of sum.stagesSummary ?? []) stages[st.type] = toNum(st.minutes) ?? 0;

    // střed spánku v lokálních minutách, pro výpočet pravidelnosti
    const startLocal = localParts(s.interval.startTime, s.interval.startUtcOffset);
    const endLocal = localParts(endIso, s.interval.endUtcOffset);
    let midpoint = null;
    if (startLocal && endLocal) {
      let sm = startLocal.minutes, em = endLocal.minutes;
      if (em < sm) em += 1440;            // přes půlnoc
      midpoint = ((sm + em) / 2) % 1440;
    }

    const rec = {
      minutesAsleep: toNum(sum.minutesAsleep) ?? 0,
      minutesAwake: toNum(sum.minutesAwake) ?? 0,
      minutesInSleepPeriod: toNum(sum.minutesInSleepPeriod) ?? 0,
      deep: stages.DEEP ?? null,
      rem: stages.REM ?? null,
      hasStages: s.type === "STAGES" && ("DEEP" in stages || "REM" in stages),
      midpoint,
      start: s.interval?.startTime && !isNaN(new Date(s.interval.startTime)) ? new Date(s.interval.startTime) : null,
      end,
    };
    const key = dayKey(end);
    // víc sessions za den (šlofíky) -> bereme tu nejdelší (hlavní spánek)
    if (!byDay[key] || rec.minutesInSleepPeriod > byDay[key].minutesInSleepPeriod) byDay[key] = rec;
  }
  return byDay;
}

// =====================================================================
// VIRTUAL AGE
// =====================================================================

const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));

function chronologicalAge(atDate) {
  const b = new Date(BIRTH_DATE);
  if (isNaN(b)) return null;
  return (atDate.getTime() - b.getTime()) / (365.2425 * 864e5);
}

function mean(arr) {
  return arr.length ? arr.reduce((a, b) => a + b, 0) / arr.length : null;
}

function stddev(arr) {
  if (arr.length < 2) return null;
  const m = mean(arr);
  return Math.sqrt(arr.reduce((a, v) => a + (v - m) ** 2, 0) / (arr.length - 1));
}

// Hodnoty z denní řady spadající do okna N dnů
function windowValues(byDay, days) {
  const from = daysAgoKey(days);
  return Object.keys(byDay).filter(k => k >= from).sort().map(k => byDay[k]);
}

// Týdenní součet aktivity. Dělí se DÉLKOU okna pokrytého daty, ne počtem
// dnů se záznamem — den bez aktivity je nula, ne chybějící hodnota, jinak
// by 3 tréninky za měsíc vyšly jako 3 tréninky týdně.
function weeklyRate(byDay, days) {
  const from = daysAgoKey(days);
  const keys = Object.keys(byDay).filter(k => k >= from).sort();
  if (!keys.length) return { weekly: null, spanDays: 0 };
  const first = new Date(keys[0] + "T00:00:00");
  const spanDays = clamp(Math.round((Date.now() - first.getTime()) / 864e5) + 1, 7, days);
  const sum = keys.reduce((a, k) => a + byDay[k], 0);
  return { weekly: sum / (spanDays / 7), spanDays };
}

// Lineární škála kolem reference: pod referencí přidává roky, nad ní ubírá,
// saturuje na ±cap při ±100 % odchylce. Používají zóny i silový trénink.
function yearsVsReference(avg, ref, cap) {
  if (avg == null || !ref) return null;
  return -cap * clamp((avg - ref) / ref, -1, 1);
}

function vo2Reference(age, sex) {
  const table = VO2_NORMS[sex] || VO2_NORMS.M;
  const ages = Object.keys(table).map(Number).sort((a, b) => a - b);
  const a = clamp(age, ages[0], ages[ages.length - 1]);
  let lo = ages[0], hi = ages[ages.length - 1];
  for (let i = 0; i < ages.length - 1; i++) {
    if (a >= ages[i] && a <= ages[i + 1]) { lo = ages[i]; hi = ages[i + 1]; break; }
  }
  if (lo === hi) return table[lo];
  const t = (a - lo) / (hi - lo);
  return table[lo] + t * (table[hi] - table[lo]);
}

// Jedno okno = jedna sada příspěvků. `data` drží už stažené řady.
function computeContributions(data, days, age) {
  const C = AGE_CONFIG;
  const rows = [];
  const add = (key, label, window, avg, ref, years, source, fmt) =>
    rows.push({ key, label, window, avg, ref, years: years ?? 0, source, fmt });

  // 1) délka spánku
  const sleepVals = windowValues(data.sleepMinutes, days);
  if (sleepVals.length >= 3) {
    const avg = mean(sleepVals);
    const h = avg / 60;
    let y;
    if (avg < C.sleepDuration.lowMin) y = (C.sleepDuration.lowMin - avg) / 60 * C.sleepDuration.yearsPerHourBelow;
    else if (avg > C.sleepDuration.highMin) y = (avg - C.sleepDuration.highMin) / 60 * C.sleepDuration.yearsPerHourAbove;
    else y = -C.sleepDuration.bonusAtRef * (1 - Math.abs(avg - C.sleepDuration.refMin) / 90);
    add("sleepDuration", "Sleep duration", sleepVals.length, avg, C.sleepDuration.refMin,
      clamp(y, -C.sleepDuration.cap, C.sleepDuration.cap), "API", v => (v / 60).toFixed(1) + " h");
  } else add("sleepDuration", "Sleep duration", sleepVals.length, null, C.sleepDuration.refMin, 0, "neutral", v => (v / 60).toFixed(1) + " h");

  // 2) pravidelnost spánku
  const mids = windowValues(data.sleepMidpoint, days);
  // střed kolem 3:00 v cyklickém měřítku, ať 23:50 a 00:10 nejsou 24 h od sebe
  const centered = mids.map(m => ((m - 180 + 720) % 1440) - 720);
  const sd = stddev(centered);
  if (sd != null) {
    const y = (sd - C.sleepConsistency.refStdMin) / 30 * C.sleepConsistency.yearsPer30Min;
    add("sleepConsistency", "Sleep consistency", centered.length, sd, C.sleepConsistency.refStdMin,
      clamp(y, -C.sleepConsistency.cap, C.sleepConsistency.cap), "API", v => Math.round(v) + " min SD");
  } else add("sleepConsistency", "Sleep consistency", centered.length, null, C.sleepConsistency.refStdMin, 0, "neutral", v => Math.round(v) + " min SD");

  // 3) kroky
  const stepVals = windowValues(data.steps, days);
  if (stepVals.length >= 3) {
    const avg = mean(stepVals);
    let y;
    if (avg < C.steps.ref) y = (C.steps.ref - avg) / 2000 * C.steps.yearsPer2000Below;
    else y = -(Math.min(avg, C.steps.saturateAt) - C.steps.ref) / 2000 * C.steps.yearsPer2000Above;
    add("steps", "Daily steps", stepVals.length, avg, C.steps.ref,
      clamp(y, -C.steps.cap, C.steps.cap), "API", v => Math.round(v).toLocaleString("en-US"));
  } else add("steps", "Daily steps", stepVals.length, null, C.steps.ref, 0, "neutral", v => Math.round(v).toLocaleString("en-US"));

  // 4+5) minuty v zónách, přepočtené na týden
  for (const [key, label, series, cfg] of [
    ["zones13", "HR zones 1-3", data.zoneModerate, C.zones13],
    ["zones45", "HR zones 4-5", data.zoneVigorous, C.zones45],
  ]) {
    const { weekly, spanDays } = weeklyRate(series, days);
    if (weekly != null && spanDays >= 7) {
      add(key, label, spanDays, weekly, cfg.refWeeklyMin,
        yearsVsReference(weekly, cfg.refWeeklyMin, cfg.cap), "API", v => Math.round(v) + " min/wk");
    } else add(key, label, spanDays, null, cfg.refWeeklyMin, 0, "neutral", v => Math.round(v) + " min/wk");
  }

  // 6) silový trénink
  const strength = weeklyRate(data.strengthMinutes, days);
  if (strength.weekly != null && strength.spanDays >= 7) {
    add("strength", "Strength activity", strength.spanDays, strength.weekly, C.strength.refWeeklyMin,
      yearsVsReference(strength.weekly, C.strength.refWeeklyMin, C.strength.cap), "API", v => Math.round(v) + " min/wk");
  } else add("strength", "Strength activity", strength.spanDays, null, C.strength.refWeeklyMin, 0, "neutral", v => Math.round(v) + " min/wk");

  // 7) klidová tepovka
  const rhrVals = windowValues(data.rhr, days);
  if (rhrVals.length >= 3) {
    const avg = mean(rhrVals);
    const y = (avg - C.rhr.ref) / 10 * C.rhr.yearsPer10Bpm;
    add("rhr", "Resting heart rate", rhrVals.length, avg, C.rhr.ref,
      clamp(y, -C.rhr.cap, C.rhr.cap), "API", v => v.toFixed(1) + " bpm");
  } else add("rhr", "Resting heart rate", rhrVals.length, null, C.rhr.ref, 0, "neutral", v => v.toFixed(1) + " bpm");

  // 8) VO2max — poslední známá hodnota (API nebo ruční konstanta)
  const vo2 = data.vo2 ?? VO2MAX_MANUAL;
  const vo2Ref = age != null ? vo2Reference(age, SEX) : null;
  if (vo2 != null && vo2Ref != null) {
    const step = VO2_DECILE_STEP[SEX] || VO2_DECILE_STEP.M;
    const y = -((vo2 - vo2Ref) / step) * C.vo2max.yearsPerDecile;
    add("vo2max", "VO2max", 1, vo2, vo2Ref, clamp(y, -C.vo2max.cap, C.vo2max.cap),
      data.vo2 != null ? "API" : "manual", v => v.toFixed(1) + " ml/kg/min");
  } else add("vo2max", "VO2max", 0, null, vo2Ref, 0, "neutral", v => v.toFixed(1) + " ml/kg/min");

  // 9) tukuprostá hmota
  let lbm = LEAN_MASS_MANUAL_KG;
  let lbmSource = LEAN_MASS_MANUAL_KG != null ? "manual" : "neutral";
  if (data.weightKg != null && data.bodyFatPct != null) {
    lbm = data.weightKg * (1 - data.bodyFatPct / 100);
    lbmSource = "API";
  }
  const hM = HEIGHT_CM / 100;
  if (lbm != null && hM > 0) {
    const ffmi = lbm / (hM * hM);
    const ref = C.leanMass.refFFMI[SEX] ?? C.leanMass.refFFMI.M;
    const y = -clamp((ffmi - ref) / C.leanMass.unitsPerCap, -1, 1) * C.leanMass.cap;
    add("leanMass", "Lean body mass", 1, ffmi, ref, y, lbmSource, v => v.toFixed(1) + " FFMI");
  } else add("leanMass", "Lean body mass", 0, null, C.leanMass.refFFMI[SEX] ?? C.leanMass.refFFMI.M, 0, "neutral", v => v.toFixed(1) + " FFMI");

  // Překryv: RHR a zóny sdílejí kardiovaskulární signál s VO2max
  const hasVo2 = rows.find(r => r.key === "vo2max").source !== "neutral";
  if (hasVo2) {
    for (const r of rows) {
      if (r.key === "rhr") { r.years *= C.overlap.rhrWhenVo2; r.overlap = C.overlap.rhrWhenVo2; }
      if (r.key === "zones13" || r.key === "zones45") { r.years *= C.overlap.zonesWhenVo2; r.overlap = C.overlap.zonesWhenVo2; }
    }
  }

  return rows;
}

// Z metrik, které přidávají roky, udělá konkrétní kroky s čísly.
// Pořadí = podle toho, kolik let daná metrika stojí.
function buildRecommendations(rows) {
  const by = (k) => rows.find(r => r.key === k);
  const out = [];
  const gap = (r) => (r.avg != null && r.ref != null) ? r.ref - r.avg : null;

  const tips = {
    zones45: (r) => {
      const g = Math.round(gap(r));
      return g > 0 ? `Add ${g} min/wk of hard cardio (2× ${Math.ceil(g / 2)} min intervals)` : null;
    },
    zones13: (r) => {
      const g = Math.round(gap(r));
      return g > 0 ? `Add ${g} min/wk brisk walking or easy zone-2 cardio` : null;
    },
    steps: (r) => {
      const g = Math.round(gap(r) / 100) * 100;
      return g > 0 ? `Walk ${g.toLocaleString("en-US")} more steps a day (~${Math.round(g / 110)} min)` : null;
    },
    strength: (r) => {
      const g = Math.round(gap(r));
      return g > 0 ? `Add ${g} min/wk of strength work` : null;
    },
    sleepDuration: (r) => {
      if (r.avg == null) return null;
      if (r.avg < AGE_CONFIG.sleepDuration.lowMin) return `Sleep ${Math.round(AGE_CONFIG.sleepDuration.refMin - r.avg)} min longer per night`;
      if (r.avg > AGE_CONFIG.sleepDuration.highMin) return `Trim sleep toward ${(AGE_CONFIG.sleepDuration.refMin / 60).toFixed(1)} h — over 9 h scores worse`;
      return null;
    },
    sleepConsistency: (r) => r.avg != null && r.avg > AGE_CONFIG.sleepConsistency.refStdMin
      ? `Keep bedtime within ±1 h — midpoint now varies ±${Math.round(r.avg)} min` : null,
    rhr: (r) => r.avg != null && r.avg > AGE_CONFIG.rhr.ref
      ? `Resting HR ${r.avg.toFixed(0)} vs ${AGE_CONFIG.rhr.ref} — zone-2 volume lowers it` : null,
    vo2max: () => null,
    leanMass: () => null,
  };

  for (const r of [...rows].filter(r => r.years > 0.05).sort((a, b) => b.years - a.years)) {
    const tip = tips[r.key]?.(r);
    if (tip) out.push({ text: tip, years: r.years });
    if (out.length >= 3) break;
  }

  // Chybějící metriky nejsou "špatné", ale stojí za odemčení
  const vo2 = by("vo2max"), lbm = by("leanMass");
  if (vo2 && vo2.source === "neutral") out.push({ text: "Set VO2MAX_MANUAL to unlock cardio fitness", years: null });
  else if (lbm && lbm.source === "neutral") out.push({ text: "Set LEAN_MASS_MANUAL_KG to unlock the 9th metric", years: null });

  return out.slice(0, 4);
}

function printDiagnostics(rows, label) {
  dbg(`\n--- Virtual Age: ${label} ---`);
  dbg("metric              window  avg            reference      years   source");
  for (const r of rows) {
    const avg = r.avg != null && r.fmt ? r.fmt(r.avg) : (r.avg != null ? String(Math.round(r.avg)) : "—");
    const ref = r.ref != null ? (r.fmt ? r.fmt(r.ref) : String(r.ref)) : "—";
    const y = (r.years >= 0 ? "+" : "") + r.years.toFixed(2);
    dbg(`${r.label.padEnd(20)}${String(r.window).padEnd(8)}${avg.padEnd(15)}${ref.padEnd(15)}${y.padEnd(8)}${r.source}${r.overlap ? ` (×${r.overlap} overlap)` : ""}`);
  }
}

async function buildVirtualAge(token) {
  const now = new Date();
  const age = chronologicalAge(now);
  const data = {
    sleepMinutes: {}, sleepMidpoint: {}, steps: {},
    zoneModerate: {}, zoneVigorous: {}, strengthMinutes: {},
    rhr: {}, vo2: null, weightKg: null, bodyFatPct: null,
  };
  const failures = [];

  // --- spánek (délka + střed) --------------------------------------
  try {
    const since = new Date(Date.now() - WINDOW_DAYS * 864e5).toISOString().replace(/\.\d{3}Z$/, "Z");
    const pts = await fetchDataPoints(token, T.sleep, `sleep.interval.end_time >= "${since}"`, 14);
    const byDay = parseSleep(pts);
    for (const [k, v] of Object.entries(byDay)) {
      data.sleepMinutes[k] = v.minutesAsleep;
      if (v.midpoint != null) data.sleepMidpoint[k] = v.midpoint;
    }
  } catch (e) { failures.push("sleep"); dbg("VA/sleep:", String(e)); }

  // --- kroky (denní agregace) --------------------------------------
  try {
    const pts = await fetchDailyRollUp(token, T.steps, WINDOW_DAYS);
    for (const p of pts) {
      const d = p.civilStartTime?.date;
      const v = toNum(p.steps?.countSum);
      if (d && v != null) data.steps[dayKey(new Date(d.year, d.month - 1, d.day))] = v;
    }
  } catch (e) { failures.push("steps"); dbg("VA/steps:", String(e)); }

  // --- zóny: středně vs. intenzivně --------------------------------
  // LIGHT se nepočítá — je to celodenní klidové pásmo (i 15 h/den), ne pohyb.
  try {
    const pts = await fetchDailyRollUp(token, T.zones, WINDOW_DAYS);
    for (const p of pts) {
      const d = p.civilStartTime?.date;
      if (!d) continue;
      const k = dayKey(new Date(d.year, d.month - 1, d.day));
      let mod = 0, vig = 0;
      for (const z of p.timeInHeartRateZone?.timeInHeartRateZones ?? []) {
        const min = (toNum(String(z.duration).replace("s", "")) ?? 0) / 60;
        if (z.heartRateZone === "MODERATE") mod += min;
        else if (z.heartRateZone === "VIGOROUS" || z.heartRateZone === "PEAK") vig += min;
      }
      data.zoneModerate[k] = mod;
      data.zoneVigorous[k] = vig;
    }
  } catch (e) {
    dbg("VA/zones primární selhaly, zkouším fallback:", String(e));
    try {
      const pts = await fetchDailyRollUp(token, T.zonesFallback, WINDOW_DAYS);
      for (const p of pts) {
        const d = p.civilStartTime?.date;
        if (!d) continue;
        const k = dayKey(new Date(d.year, d.month - 1, d.day));
        const z = p.activeZoneMinutes ?? {};
        // Fitbit počítá intenzivní minuty dvojnásobně → dělíme dvěma
        data.zoneModerate[k] = toNum(z.sumInFatBurnHeartZone) ?? 0;
        data.zoneVigorous[k] = ((toNum(z.sumInCardioHeartZone) ?? 0) + (toNum(z.sumInPeakHeartZone) ?? 0)) / 2;
      }
    } catch (e2) { failures.push("zones"); dbg("VA/zones fallback:", String(e2)); }
  }

  // --- silový trénink z cvičení ------------------------------------
  try {
    // exercise nepodporuje ?filter= (INVALID_DATA_POINT_FILTER_DATA_TYPE_MEMBER),
    // takže se stahuje bez filtru a okno se ořízne až tady
    const cutoff = daysAgoKey(WINDOW_DAYS);
    const pts = await fetchDataPoints(token, T.exercise, null, 14);
    if (pts.length) dbg("RAW exercise dataPoint:\n" + JSON.stringify(pts[0], null, 2).slice(0, 900));
    for (const p of pts) {
      const e = p.exercise;
      const startIso = e?.interval?.startTime;
      if (!startIso) continue;
      const k = dayKey(new Date(startIso));
      if (k < cutoff) continue;
      if (!(k in data.strengthMinutes)) data.strengthMinutes[k] = 0;
      const label = `${e.exerciseType ?? ""} ${e.displayName ?? ""}`;
      if (!STRENGTH_RE.test(label)) continue;
      const sec = toNum(String(e.activeDuration ?? "").replace("s", ""));
      const mins = sec != null ? sec / 60
        : (new Date(e.interval.endTime) - new Date(startIso)) / 60000;
      if (isFinite(mins)) data.strengthMinutes[k] += Math.min(mins, MAX_SESSION_MIN);
    }
  } catch (e) { failures.push("exercise"); dbg("VA/exercise:", String(e)); }

  // --- klidová tepovka ---------------------------------------------
  try {
    const pts = await fetchDataPoints(token, T.rhr, null, 6);
    if (pts.length) dbg("RAW " + T.rhr + " dataPoint:\n" + JSON.stringify(pts[0], null, 2));
    data.rhr = parseDailySeries(pts, T.rhr);
  } catch (e) { failures.push("rhr"); dbg("VA/rhr:", String(e)); }

  // --- VO2max: zkusit všechna kandidátní ID ------------------------
  for (const type of DATA_TYPE_VO2) {
    try {
      const pts = await fetchDataPoints(token, type, null, 2);
      if (!pts.length) { dbg(`VA/VO2: ${type} → 200, ale žádná data`); continue; }
      dbg(`VA/VO2: ${type} → 200 S DATY, použij ho v DATA_TYPE_VO2`);
      dbg("RAW " + type + ":\n" + JSON.stringify(pts[0], null, 2).slice(0, 600));
      const series = parseDailySeries(pts, type);
      const keys = Object.keys(series).sort();
      if (keys.length) { data.vo2 = series[keys[keys.length - 1]]; break; }
    } catch (e) { dbg(`VA/VO2: ${type} nedostupné (${String(e).slice(0, 60)})`); }
  }

  // --- váha a tělesný tuk ------------------------------------------
  try {
    const pts = await fetchDataPoints(token, T.weight, null, 2);
    const series = parseDailySeries(pts, T.weight);
    const keys = Object.keys(series).sort();
    if (keys.length) data.weightKg = series[keys[keys.length - 1]] / 1000; // gramy → kg
  } catch (e) { dbg("VA/weight:", String(e)); }
  try {
    const pts = await fetchDataPoints(token, T.bodyFat, null, 2);
    if (pts.length) {
      dbg("RAW body-fat:\n" + JSON.stringify(pts[0], null, 2).slice(0, 500));
      const series = parseDailySeries(pts, T.bodyFat);
      const keys = Object.keys(series).sort();
      if (keys.length) data.bodyFatPct = series[keys[keys.length - 1]];
    }
  } catch (e) { dbg("VA/bodyFat:", String(e)); }

  // --- výpočet ------------------------------------------------------
  const rowsLong = computeContributions(data, WINDOW_DAYS, age);
  const rowsShort = computeContributions(data, PACE_WINDOW_DAYS, age);
  printDiagnostics(rowsLong, `${WINDOW_DAYS}denní okno`);

  const sumLong = rowsLong.reduce((a, r) => a + r.years, 0);
  const sumShort = rowsShort.reduce((a, r) => a + r.years, 0);
  const used = rowsLong.filter(r => r.source !== "neutral").length;
  const daysAvailable = Math.max(
    Object.keys(data.sleepMinutes).length,
    Object.keys(data.steps).length,
    Object.keys(data.rhr).length);

  const pace = sumShort - sumLong;
  const paceDir = Math.abs(pace) < 0.3 ? "stable" : (pace < 0 ? "improving" : "worsening");

  dbg(`\nchronologický věk: ${age?.toFixed(1)} | součet příspěvků: ${sumLong >= 0 ? "+" : ""}${sumLong.toFixed(2)} y`);
  dbg(`Virtual Age: ${(age + sumLong).toFixed(1)} | metrik s daty: ${used}/9 | dnů dat: ${daysAvailable}`);
  dbg(`Pace of Aging: 30d ${sumShort >= 0 ? "+" : ""}${sumShort.toFixed(2)} − 180d ${sumLong >= 0 ? "+" : ""}${sumLong.toFixed(2)} = ${pace >= 0 ? "+" : ""}${pace.toFixed(2)} → ${paceDir}`);
  if (failures.length) dbg("nedostupné: " + failures.join(", "));

  // co skóre nejvíc táhne — pro rozpis ve velkém widgetu
  const drivers = rowsLong
    .filter(r => Math.abs(r.years) >= 0.05)
    .sort((a, b) => Math.abs(b.years) - Math.abs(a.years))
    .slice(0, 4)
    .map(r => ({ label: r.label, years: r.years, avg: r.avg != null && r.fmt ? r.fmt(r.avg) : null }));

  // celý rozpis pro velkou variantu widgetu
  const metrics = rowsLong.map(r => ({
    key: r.key, label: r.label, years: r.years, source: r.source,
    value: r.avg != null && r.fmt ? r.fmt(r.avg) : null,
    ref: r.ref != null && r.fmt ? r.fmt(r.ref) : (r.ref != null ? String(r.ref) : null),
  }));

  return {
    computedAt: new Date().toISOString(),
    chronoAge: age,
    drivers,
    metrics,
    recommendations: buildRecommendations(rowsLong),
    virtualAge: age != null ? age + sumLong : null,
    delta: sumLong,
    pace, paceDir,
    metricsUsed: used, metricsTotal: 9,
    daysAvailable,
    calibrating: daysAvailable < WINDOW_MIN_DAYS,
  };
}


// -------------------------------------------------------------- cache

function cachePath(file) {
  const fm = FileManager.local();
  return fm.joinPath(fm.documentsDirectory(), file);
}

function saveCache(file, vm) {
  try { FileManager.local().writeString(cachePath(file), JSON.stringify(vm)); }
  catch (e) { dbg("cache write selhal:", String(e)); }
}

function loadCache(file) {
  try {
    const fm = FileManager.local();
    if (!fm.fileExists(cachePath(file))) return null;
    return JSON.parse(fm.readString(cachePath(file)));
  } catch (e) { return null; }
}

// Virtual Age se hýbe pomalu — přepočítává se nejvýš jednou za VIRTUAL_AGE_TTL_H,
// jinak by každý refresh widgetu stahoval 180 dnů dat.
async function getVirtualAge() {
  const cached = loadCache(AGE_CACHE_FILE);
  if (cached?.computedAt && !cached.stale) {
    const ageH = (Date.now() - new Date(cached.computedAt).getTime()) / 3600e3;
    if (ageH < VIRTUAL_AGE_TTL_H) {
      dbg(`Virtual Age z cache (stará ${ageH.toFixed(1)} h)`);
      return cached;
    }
  }
  try {
    const token = await getAccessToken();
    const fresh = await buildVirtualAge(token);
    saveCache(AGE_CACHE_FILE, fresh);
    return fresh;
  } catch (e) {
    dbg("Virtual Age selhal:", String(e));
    if (cached) return { ...cached, stale: true };
    throw e;
  }
}

// ------------------------------------------------------------- vzhled

const UI = {
  bgTop: "#0b0f16", bgBottom: "#151d2c",
  text: "#f2f5f9", dim: "#8b93a1", faint: "#525a68",
  divider: "#1e2634",
  younger: "#30d158", older: "#ff9f0a",
};

function nightGradient() {
  const g = new LinearGradient();
  g.colors = [new Color(UI.bgTop), new Color(UI.bgBottom)];
  g.locations = [0, 1];
  g.startPoint = new Point(0, 0);
  g.endPoint = new Point(0, 1);
  return g;
}

function txt(stack, text, font, colorCss) {
  const t = stack.addText(text);
  t.font = font;
  t.textColor = new Color(colorCss);
  return t;
}

const CONTENT_W = 306; // šířka velkého widgetu minus vodorovné odsazení

function sectionLabel(w, text) {
  txt(w, text, Font.semiboldSystemFont(9), UI.faint);
}

function divider(w) {
  const d = w.addStack();
  d.size = new Size(CONTENT_W, 1);
  d.backgroundColor = new Color(UI.divider);
}

// Jeden řádek tabulky metrik: název | naměřeno vs reference | roky
function addMetricRow(w, m) {
  const row = w.addStack();
  row.layoutHorizontally();
  row.centerAlignContent();

  const neutral = m.source === "neutral";
  const younger = m.years < 0;

  const dot = row.addStack();
  dot.size = new Size(4, 4);
  dot.cornerRadius = 2;
  dot.backgroundColor = new Color(neutral ? UI.faint : younger ? UI.younger : UI.older);

  row.addSpacer(6);
  const name = row.addStack();
  name.layoutHorizontally();
  name.size = new Size(104, 13);
  const t = txt(name, m.label, Font.systemFont(10), neutral ? UI.faint : UI.text);
  t.lineLimit = 1;
  t.minimumScaleFactor = 0.8;

  const val = row.addStack();
  val.layoutHorizontally();
  val.size = new Size(122, 13);
  const v = txt(val, m.value ? `${m.value}  /  ${m.ref ?? "—"}` : "no data", Font.systemFont(9), UI.dim);
  v.lineLimit = 1;
  v.minimumScaleFactor = 0.7;

  row.addSpacer();
  txt(row, neutral ? "—" : `${m.years >= 0 ? "+" : "−"}${Math.abs(m.years).toFixed(2)}`,
    Font.mediumSystemFont(10), neutral ? UI.faint : younger ? UI.younger : UI.older);
}

function buildWidget(va) {
  const w = new ListWidget();
  w.backgroundGradient = nightGradient();
  w.setPadding(14, 16, 12, 16);
  w.refreshAfterDate = new Date(Date.now() + 60 * 60 * 1000);

  // --- hlavička: číslo, delta, tempo ---
  const head = w.addStack();
  head.layoutHorizontally();
  txt(head, "VIRTUAL AGE", Font.semiboldSystemFont(10), UI.dim);
  head.addSpacer();
  txt(head, `${va.metricsUsed}/${va.metricsTotal} metrics`, Font.systemFont(9), UI.faint);

  w.addSpacer(2);

  const row = w.addStack();
  row.layoutHorizontally();
  row.bottomAlignContent();
  const younger = va.delta < 0;
  const big = txt(row, va.virtualAge != null ? va.virtualAge.toFixed(1) : "—",
    Font.heavySystemFont(38), UI.text);
  big.lineLimit = 1;
  big.minimumScaleFactor = 0.7;
  row.addSpacer(7);
  const dl = row.addStack();
  dl.layoutVertically();
  dl.addSpacer();
  txt(dl, `${va.delta >= 0 ? "+" : "−"}${Math.abs(va.delta).toFixed(1)}y`,
    Font.semiboldSystemFont(15), younger ? UI.younger : UI.older);
  dl.addSpacer(6);
  row.addSpacer();
  const pace = row.addStack();
  pace.layoutVertically();
  pace.addSpacer();
  const paceLine = pace.addStack();
  paceLine.layoutHorizontally();
  paceLine.addSpacer();
  const arrow = va.paceDir === "improving" ? "↓" : va.paceDir === "worsening" ? "↑" : "→";
  const paceColor = va.paceDir === "improving" ? UI.younger : va.paceDir === "worsening" ? UI.older : UI.dim;
  txt(paceLine, arrow, Font.boldSystemFont(14), paceColor);
  txt(paceLine, " " + va.paceDir, Font.mediumSystemFont(11), paceColor);
  pace.addSpacer(7);

  w.addSpacer(1);
  const df = new DateFormatter();
  df.dateFormat = "HH:mm";
  const when = df.string(new Date(va.computedAt));
  const ctxLine = w.addStack();
  ctxLine.layoutHorizontally();
  txt(ctxLine, va.calibrating
    ? `calibrating · ${va.daysAvailable}d of data (need ${WINDOW_MIN_DAYS})`
    : `vs chronological ${va.chronoAge.toFixed(1)} · ${va.daysAvailable}d window`,
    Font.systemFont(9), UI.faint);
  txt(ctxLine, va.stale ? `  ·  ⚠︎ offline ${when}` : `  ·  ${when}`,
    Font.systemFont(9), va.stale ? "#ff9f0a" : UI.faint);

  // --- všech 9 metrik ---
  w.addSpacer(9);
  const th = w.addStack();
  th.layoutHorizontally();
  sectionLabel(th, "ALL METRICS");
  th.addSpacer();
  txt(th, "measured / reference", Font.systemFont(8), UI.faint);
  w.addSpacer(4);
  divider(w);
  w.addSpacer(5);

  for (const [i, m] of (va.metrics ?? []).entries()) {
    if (i) w.addSpacer(3);
    addMetricRow(w, m);
  }

  // --- doporučení ---
  const recs = (va.recommendations ?? []).slice(0, 3);
  if (recs.length) {
    w.addSpacer(9);
    sectionLabel(w, "DO THIS NEXT");
    w.addSpacer(4);
    divider(w);
    w.addSpacer(5);
    for (const [i, r] of recs.entries()) {
      if (i) w.addSpacer(4);
      const line = w.addStack();
      line.layoutHorizontally();
      const bullet = line.addStack();
      bullet.size = new Size(4, 4);
      bullet.cornerRadius = 2;
      bullet.backgroundColor = new Color(r.years == null ? UI.faint : UI.older);
      line.addSpacer(6);
      const tx = txt(line, r.text, Font.systemFont(10), UI.text);
      tx.lineLimit = 2;
      tx.minimumScaleFactor = 0.8;
      if (r.years != null) {
        line.addSpacer();
        txt(line, `${r.years.toFixed(1)}y`, Font.mediumSystemFont(9), UI.older);
      }
    }
  }

  w.addSpacer();
  return w;
}

function buildErrorWidget(message) {
  const w = new ListWidget();
  w.backgroundGradient = nightGradient();
  w.setPadding(13, 16, 11, 16);
  const t = w.addText("⚠️ Virtual Age — error");
  t.font = Font.mediumSystemFont(12);
  t.textColor = new Color("#ff9f0a");
  w.addSpacer(4);
  const m = w.addText(message);
  m.font = Font.systemFont(10);
  m.textColor = new Color(UI.text);
  m.minimumScaleFactor = 0.5;
  return w;
}

// ---------------------------------------------------------------- main

let widget;
try {
  widget = buildWidget(await getVirtualAge());
} catch (e) {
  widget = buildErrorWidget(String(e.message || e));
}

if (config.runsInWidget) Script.setWidget(widget);
else await widget.presentLarge();
Script.complete();
```

### `widget.js` — Kroky dnes

```js
// Kroky dnes — Google Health API widget pro Scriptable (iOS)
// Vlož celý tento soubor do nového skriptu ve Scriptable.
//
// Data čte z Google Health API v4 (health.googleapis.com), kam se synchronizuje
// tvůj Fitbit. Kroky chodí do API ze dvou zdrojů (Fitbit + Apple Health z iPhonu)
// a sčítaly by se dvakrát, proto se počítá jen platforma níže.

const CLIENT_ID = "TVUJ_CLIENT_ID.apps.googleusercontent.com";
const CLIENT_SECRET = "TVUJ_CLIENT_SECRET";
const REFRESH_TOKEN = "TVUJ_REFRESH_TOKEN";

// "FITBIT" = kroky z Fitbitu, "HEALTH_KIT" = kroky z iPhonu/Apple Health,
// null = sečíst všechno (pozor, duplikuje se).
const PLATFORM = "FITBIT";

const STEP_GOAL = 10000; // denní cíl kroků

const UI = {
  bgTop: "#0b0f16", bgBottom: "#151d2c",
  text: "#f2f5f9", dim: "#8b93a1", faint: "#525a68",
  accent: "#2fd4c6", track: "#222b3a",
};

// Access token platí jen ~1 hodinu, proto se při každém běhu mění čerstvý
// z refresh tokenu. Uložený access token by za hodinu přestal fungovat.
async function getAccessToken() {
  const req = new Request("https://oauth2.googleapis.com/token");
  req.method = "POST";
  req.headers = { "Content-Type": "application/x-www-form-urlencoded" };
  req.body = [
    `client_id=${encodeURIComponent(CLIENT_ID)}`,
    `client_secret=${encodeURIComponent(CLIENT_SECRET)}`,
    `refresh_token=${encodeURIComponent(REFRESH_TOKEN)}`,
    `grant_type=refresh_token`,
  ].join("&");
  const res = await req.loadJSON();
  if (!res.access_token) {
    throw new Error("Token: " + (res.error_description || res.error || "unknown"));
  }
  return res.access_token;
}

async function getStepsToday(token) {
  const now = new Date();
  const today = [now.getFullYear(), now.getMonth() + 1, now.getDate()];

  let total = 0;
  let pageToken = null;

  // Body jdou od nejnovějších; jakmile narazíme na starší den, končíme.
  for (let page = 0; page < 5; page++) {
    let url = "https://health.googleapis.com/v4/users/me/dataTypes/steps/dataPoints?pageSize=1000";
    if (pageToken) url += "&pageToken=" + encodeURIComponent(pageToken);

    const req = new Request(url);
    req.headers = { "Authorization": "Bearer " + token, "Accept": "application/json" };
    const res = await req.loadJSON();
    if (res.error) {
      throw new Error("Health API: " + (res.error.message || res.error.status));
    }

    for (const p of res.dataPoints ?? []) {
      const civ = p.steps?.interval?.civilStartTime?.date;
      if (!civ) continue;
      const isToday = civ.year === today[0] && civ.month === today[1] && civ.day === today[2];
      if (!isToday) return total;
      if (PLATFORM && p.dataSource?.platform !== PLATFORM) continue;
      total += Number(p.steps.count ?? 0);
    }

    pageToken = res.nextPageToken;
    if (!pageToken) break;
  }
  return total;
}

function buildWidget(steps) {
  const w = new ListWidget();
  const g = new LinearGradient();
  g.colors = [new Color(UI.bgTop), new Color(UI.bgBottom)];
  g.locations = [0, 1];
  g.startPoint = new Point(0, 0);
  g.endPoint = new Point(0, 1);
  w.backgroundGradient = g;
  w.setPadding(14, 16, 12, 16);

  const label = w.addText("STEPS TODAY");
  label.font = Font.semiboldSystemFont(10);
  label.textColor = new Color(UI.dim);

  w.addSpacer(3);

  const big = w.addText(steps.toLocaleString("en-US"));
  big.font = Font.heavySystemFont(32);
  big.textColor = new Color(UI.text);
  big.minimumScaleFactor = 0.7;
  big.lineLimit = 1;

  w.addSpacer(8);

  // progress k dennímu cíli
  const barWidth = 126;
  const bar = w.addStack();
  bar.layoutHorizontally();
  bar.size = new Size(barWidth, 6);
  bar.backgroundColor = new Color(UI.track);
  bar.cornerRadius = 3;
  const done = Math.min(1, steps / STEP_GOAL);
  if (done > 0) {
    const fill = bar.addStack();
    fill.size = new Size(Math.max(4, Math.round(barWidth * done)), 6);
    fill.backgroundColor = new Color(UI.accent);
    fill.cornerRadius = 3;
  }

  w.addSpacer(5);

  const info = w.addStack();
  info.layoutHorizontally();
  const pct = info.addText(`${Math.round(100 * steps / STEP_GOAL)}% of goal`);
  pct.font = Font.semiboldSystemFont(10);
  pct.textColor = new Color(UI.accent);
  const rest = info.addText(steps >= STEP_GOAL
    ? " · goal reached"
    : ` · ${(STEP_GOAL - steps).toLocaleString("en-US")} to go`);
  rest.font = Font.systemFont(10);
  rest.textColor = new Color(UI.dim);

  w.addSpacer();

  const foot = w.addStack();
  foot.layoutHorizontally();
  foot.addSpacer();
  const df = new DateFormatter();
  df.dateFormat = "HH:mm";
  const upd = foot.addText(df.string(new Date()));
  upd.font = Font.systemFont(8);
  upd.textColor = new Color(UI.faint);

  w.refreshAfterDate = new Date(Date.now() + 15 * 60 * 1000);
  return w;
}

function buildErrorWidget(message) {
  const w = new ListWidget();
  w.backgroundColor = new Color(UI.bgTop);
  const t = w.addText("⚠️ Error");
  t.font = Font.mediumSystemFont(12);
  t.textColor = new Color("#ff9f0a");
  w.addSpacer(4);
  const m = w.addText(message);
  m.font = Font.systemFont(10);
  m.textColor = new Color(UI.text);
  m.minimumScaleFactor = 0.5;
  return w;
}

let widget;
try {
  const token = await getAccessToken();
  const steps = await getStepsToday(token);
  widget = buildWidget(steps);
} catch (e) {
  widget = buildErrorWidget(String(e.message || e));
}

if (config.runsInWidget) Script.setWidget(widget);
else widget.presentSmall();
Script.complete();
```

### `widget-alarm.js` — Alarm panel

```js
// =====================================================================
// Alarm panel — Scriptable, medium widget
// =====================================================================
// iOS nedovolí widgetu nastavit budík v Hodinách přímo — klepnutí na
// dlaždici proto spustí zkratku ve Zkratkách, která budík vytvoří.
//
// Jednorázové nastavení v aplikaci Zkratky (Shortcuts):
//   1) Nová zkratka, pojmenuj ji přesně "Set Alarm".
//   2) Přidej akci "Vytvořit budík" (Create Alarm) a u pole času vyber
//      proměnnou "Vstup zkratky" (Shortcut Input).
//   3) V detailech zkratky povol příjem vstupu typu Text z URL.
// Pak klepnutí na dlaždici 06:30 vytvoří budík na 6:30.
//
// PRESETS níže si uprav podle sebe (HH:MM, 24h formát).
// =====================================================================

const SHORTCUT_NAME = "Set Alarm";
const PRESETS = ["05:30", "06:00", "06:30", "07:00", "07:30"];

const UI = {
  bgTop: "#0b0f16", bgBottom: "#151d2c",
  text: "#f2f5f9", dim: "#8b93a1", faint: "#525a68",
  pill: "#1d2636", accent: "#2fd4c6", accentText: "#062420",
};

function alarmUrl(hhmm) {
  return "shortcuts://run-shortcut?name=" + encodeURIComponent(SHORTCUT_NAME)
    + "&input=text&text=" + encodeURIComponent(hhmm);
}

// čas za 8 hodin, zaokrouhlený na 5 minut — "usínám teď"
function plus8h() {
  const d = new Date(Date.now() + 8 * 3600 * 1000);
  const m = Math.round(d.getMinutes() / 5) * 5;
  if (m === 60) { d.setHours(d.getHours() + 1); d.setMinutes(0); }
  else d.setMinutes(m);
  return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
}

function nightGradient() {
  const g = new LinearGradient();
  g.colors = [new Color(UI.bgTop), new Color(UI.bgBottom)];
  g.locations = [0, 1];
  g.startPoint = new Point(0, 0);
  g.endPoint = new Point(0, 1);
  return g;
}

function tile(row, label, sub, url, accent) {
  const s = row.addStack();
  s.layoutVertically();
  s.size = new Size(96, 38);
  s.backgroundColor = new Color(accent ? UI.accent : UI.pill);
  s.cornerRadius = 11;
  s.url = url;

  s.addSpacer();
  const lineMain = s.addStack();
  lineMain.layoutHorizontally();
  lineMain.addSpacer();
  const t = lineMain.addText(label);
  t.font = Font.semiboldSystemFont(sub ? 13 : 15);
  t.textColor = new Color(accent ? UI.accentText : UI.text);
  lineMain.addSpacer();

  if (sub) {
    const lineSub = s.addStack();
    lineSub.layoutHorizontally();
    lineSub.addSpacer();
    const st = lineSub.addText(sub);
    st.font = Font.mediumSystemFont(8);
    st.textColor = new Color(accent ? UI.accentText : UI.faint);
    lineSub.addSpacer();
  }
  s.addSpacer();
}

function buildWidget() {
  const w = new ListWidget();
  w.backgroundGradient = nightGradient();
  w.setPadding(12, 16, 10, 16);

  const head = w.addStack();
  head.layoutHorizontally();
  const title = head.addText("ALARM");
  title.font = Font.semiboldSystemFont(10);
  title.textColor = new Color(UI.dim);
  head.addSpacer();
  const hint = head.addText("tap a time to set it");
  hint.font = Font.systemFont(8);
  hint.textColor = new Color(UI.faint);

  w.addSpacer(7);

  const row1 = w.addStack();
  row1.layoutHorizontally();
  row1.spacing = 9;
  for (const t of PRESETS.slice(0, 3)) tile(row1, t, null, alarmUrl(t), false);

  w.addSpacer(8);

  const row2 = w.addStack();
  row2.layoutHorizontally();
  row2.spacing = 9;
  for (const t of PRESETS.slice(3, 5)) tile(row2, t, null, alarmUrl(t), false);
  const smart = plus8h();
  tile(row2, smart, "sleep 8h from now", alarmUrl(smart), true);

  w.addSpacer();
  return w;
}

const widget = buildWidget();
if (config.runsInWidget) Script.setWidget(widget);
else await widget.presentMedium();
Script.complete();
```

### `run-local.mjs` — lokální náhled

```js
// =====================================================================
// Lokální spouštěč Scriptable widgetů — node run-local.mjs [soubor.js]
// =====================================================================
// Nasimuluje Scriptable API (ListWidget, Request, Font, …), spustí
// widget skript proti živému Google Health API a vyrenderuje výsledek
// do preview.html (rozměry medium widgetu, 2× zvětšeno).
//
// Použití:
//   node run-local.mjs                      # widget-readiness.js
//   node run-local.mjs widget.js            # kroky
//   open preview.html
// =====================================================================

import { readFileSync, writeFileSync, existsSync, mkdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import os from "node:os";

const HERE = dirname(fileURLToPath(import.meta.url));
const SCRIPT = process.argv[2] ?? "widget-readiness.js";
const CACHE_DIR = join(os.tmpdir(), "scriptable-local-cache");
mkdirSync(CACHE_DIR, { recursive: true });

// ------------------------------------------------------ shim: základ

class Color {
  constructor(css) { this.css = css; }
}

class Font {
  constructor(size, weight) { this.size = size; this.weight = weight; }
  static systemFont(s) { return new Font(s, 400); }
  static mediumSystemFont(s) { return new Font(s, 500); }
  static semiboldSystemFont(s) { return new Font(s, 600); }
  static boldSystemFont(s) { return new Font(s, 700); }
  static heavySystemFont(s) { return new Font(s, 800); }
}

class Point { constructor(x, y) { this.x = x; this.y = y; } }
class Size { constructor(w, h) { this.width = w; this.height = h; } }

class LinearGradient {
  constructor() { this.colors = []; this.locations = []; this.startPoint = null; this.endPoint = null; }
}

class DateFormatter {
  string(d) {
    // widgety používají jen "HH:mm"
    return this.dateFormat
      .replace("HH", String(d.getHours()).padStart(2, "0"))
      .replace("mm", String(d.getMinutes()).padStart(2, "0"));
  }
}

class Request {
  constructor(url) { this.url = url; this.method = "GET"; this.headers = {}; this.body = null; }
  async loadJSON() {
    const res = await fetch(this.url, {
      method: this.method,
      headers: this.headers,
      body: this.body ?? undefined,
    });
    return res.json();
  }
}

const FileManager = {
  local: () => ({
    documentsDirectory: () => CACHE_DIR,
    joinPath: (a, b) => join(a, b),
    fileExists: (p) => existsSync(p),
    readString: (p) => readFileSync(p, "utf8"),
    writeString: (p, s) => writeFileSync(p, s),
  }),
};

// --------------------------------------------- shim: strom widgetu

class WidgetText {
  constructor(text) {
    this.kind = "text"; this.text = text;
    this.font = Font.systemFont(12); this.textColor = new Color("#000");
    this.lineLimit = 0; this.minimumScaleFactor = 1;
  }
}

class WidgetSpacer {
  constructor(length) { this.kind = "spacer"; this.length = length ?? null; }
}

class WidgetStack {
  constructor() {
    this.kind = "stack"; this.children = [];
    this.vertical = false; this.align = "top"; this.spacing = 0;
    this.size = null; this.backgroundColor = null; this.cornerRadius = 0;
    this.url = null;
  }
  layoutVertically() { this.vertical = true; }
  layoutHorizontally() { this.vertical = false; }
  centerAlignContent() { this.align = "center"; }
  bottomAlignContent() { this.align = "bottom"; }
  addStack() { const s = new WidgetStack(); this.children.push(s); return s; }
  addText(t) { const e = new WidgetText(t); this.children.push(e); return e; }
  addSpacer(l) { const e = new WidgetSpacer(l); this.children.push(e); return e; }
}

let presented = null;

class ListWidget extends WidgetStack {
  constructor() {
    super();
    this.vertical = true;
    this.padding = { top: 16, left: 16, bottom: 16, right: 16 };
    this.backgroundGradient = null;
    this.refreshAfterDate = null;
  }
  setPadding(t, l, b, r) { this.padding = { top: t, left: l, bottom: b, right: r }; }
  async presentMedium() { presented = this; }
  async presentSmall() { presented = this; }
  async presentLarge() { presented = this; }
}

const Script = {
  setWidget(w) { presented = w; },
  complete() {},
};

const config = { runsInWidget: false, widgetFamily: "medium" };

// ------------------------------------------------------ render: HTML

const FONT_STACK = `-apple-system, 'SF Pro Text', 'Helvetica Neue', sans-serif`;

function styleOf(el, parentVertical) {
  const s = [];
  if (el.kind === "spacer") {
    if (el.length == null) s.push("flex: 1 1 0");
    else s.push(`flex: 0 0 ${el.length}px`, parentVertical ? `height: ${el.length}px` : `width: ${el.length}px`);
    return s.join("; ");
  }
  if (el.kind === "text") {
    s.push(`font-size: ${el.font.size}px`, `font-weight: ${el.font.weight}`,
      `color: ${el.textColor.css}`, "white-space: pre", "line-height: 1.2");
    return s.join("; ");
  }
  // stack
  s.push("display: flex", `flex-direction: ${el.vertical ? "column" : "row"}`);
  s.push(el.align === "center" ? "align-items: center" : el.align === "bottom" ? "align-items: flex-end" : "align-items: flex-start");
  if (el.spacing) s.push(`gap: ${el.spacing}px`);
  if (el.size) {
    if (el.size.width) s.push(`width: ${el.size.width}px`);
    if (el.size.height) s.push(`height: ${el.size.height}px`);
    s.push("flex: 0 0 auto");
  }
  if (el.backgroundColor) s.push(`background: ${el.backgroundColor.css}`);
  if (el.cornerRadius) s.push(`border-radius: ${el.cornerRadius}px`);
  return s.join("; ");
}

function esc(t) {
  return t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

function renderEl(el, parentVertical) {
  const style = styleOf(el, parentVertical);
  if (el.kind === "spacer") return `<div style="${style}"></div>`;
  if (el.kind === "text") return `<span style="${style}">${esc(el.text)}</span>`;
  return `<div style="${style}">${el.children.map(c => renderEl(c, el.vertical)).join("")}</div>`;
}

function renderWidget(w) {
  const grad = w.backgroundGradient;
  const bg = grad
    ? `linear-gradient(to bottom, ${grad.colors.map((c, i) => `${c.css} ${Math.round((grad.locations[i] ?? i) * 100)}%`).join(", ")})`
    : "#000";
  const p = w.padding;
  const body = w.children.map(c => renderEl(c, true)).join("");
  return `<!doctype html>
<meta charset="utf-8">
<title>${SCRIPT} — local preview</title>
<body style="margin:0; padding:40px; background:#1c1c1e; display:flex; justify-content:center; font-family:${FONT_STACK};">
<div style="zoom:2; width:329px; height:155px; box-sizing:border-box; border-radius:22px; overflow:hidden;
  padding:${p.top}px ${p.right}px ${p.bottom}px ${p.left}px;
  background:${bg}; display:flex; flex-direction:column; align-items:stretch;">
${body}
</div>
</body>`;
}

// ---------------------------------------------------------------- run

const src = readFileSync(join(HERE, SCRIPT), "utf8");
const shims = {
  Request, FileManager, ListWidget, LinearGradient, Color, Point, Size,
  Font, DateFormatter, Script, config,
};
const run = new Function(...Object.keys(shims), `return (async () => {\n${src}\n})();`);
await run(...Object.values(shims));

if (!presented) { console.error("skript žádný widget nevytvořil"); process.exit(1); }
const out = join(HERE, "preview.html");
writeFileSync(out, renderWidget(presented));
console.log("OK →", out);
```

