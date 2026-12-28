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
