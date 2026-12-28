import SwiftUI
import ZdraveCore

enum DebugFlags {
    /// Simulator screenshots: `-ZDScrollBottom YES` opens long screens scrolled to the end and expands recommendations.
    static var scrollBottom: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "ZDScrollBottom")
        #else
        false
        #endif
    }
}

/// Where the current value sits: above, inside or below what's normal (for you, or the metric's own bands).
enum MetricLevel { case higher, normal, lower }

/// The full explanation of a number: what it is, why it matters, what a high or a low value means, what moves it,
/// when to act, what Zdrave can't measure well, and where the facts come from. Shown behind every ⓘ and as a card
/// on each detail screen. Rule: no claim without a source or a plain statement that it is Zdrave's own choice.
struct MetricGuide {
    var what: String
    var why: String
    var higherTitle = "Higher than your normal range"
    var higher: String
    var lowerTitle = "Lower than your normal range"
    var lower: String
    var affects: String
    var act: String?
    var limits: String?
    var sources: [String] = []
}

extension GlossaryTerm {
    var guide: MetricGuide? {
        switch self {
        // MARK: Heart and vitals
        case .heartRate:
            MetricGuide(
                what: "How fast your heart beats, minute by minute, through the day and night.",
                why: "It shows effort, how you recover after it, and how calm you are at rest.",
                higherTitle: "Higher than usual",
                higher: "Normal during exercise, stairs or excitement. Without a reason it can come from caffeine, heat, dehydration, stress, alcohol the night before or an oncoming illness.",
                lowerTitle: "Lower than usual",
                lower: "Normal during rest and sleep. Fitter people have lower heart rates at rest.",
                affects: "Movement, posture, caffeine, nicotine, heat, dehydration, stress, illness, some medications.",
                act: "A resting heart rate above 100 without a reason, a very irregular rhythm, palpitations with dizziness, or chest pain: see a doctor. Don't wait for a score.",
                limits: "Wrist sensors can lag or misread during fast arm movement (lifting, boxing), so short spikes may be noise.",
                sources: ["American Heart Association: adult resting heart rate is usually 60-100 bpm"]
            )
        case .rhr:
            MetricGuide(
                what: "Your lowest steady heart rate, measured overnight by your Fitbit.",
                why: "A lower resting heart rate usually means a fitter heart. A rise of a few beats above your normal often comes before you feel run down or ill.",
                higher: "Common after hard training, alcohol, a late heavy meal, short sleep, dehydration, heat, stress or an oncoming infection. One night is noise; several nights in a row is a signal to take it easier.",
                lower: "Usually good: better fitness or good recovery. It drops slowly over weeks of regular endurance training.",
                affects: "Fitness, sleep, alcohol, illness, stress, heat, caffeine, some medications (beta blockers lower it).",
                act: "Most adults rest at 60-100 bpm; fit people are often lower. Below 50 with dizziness or fainting, or above 100 at rest, is worth checking with a doctor.",
                sources: [
                    "American Heart Association: adult resting heart rate is usually 60-100 bpm",
                    "Zhang et al. 2016, CMAJ: higher resting heart rate is linked to higher mortality",
                    "Mishra et al. 2020, Nature Biomedical Engineering: resting heart rate rose before COVID-19 symptoms",
                ]
            )
        case .hrv:
            MetricGuide(
                what: "Heart-rate variability: how much the time between heartbeats varies during sleep (RMSSD, in milliseconds).",
                why: "It reflects the \"rest and digest\" side of your nervous system. When your body is dealing with strain, alcohol, poor sleep or illness, HRV usually drops.",
                higher: "Usually a sign of good recovery. A one-off spike can also happen; trust the trend over several days more than a single night.",
                lower: "Your body is under some strain: hard training, short sleep, alcohol (even a little), stress or an oncoming illness. One low night is common; several in a row mean ease off and sleep more.",
                affects: "Age (it falls as you get older), genetics, fitness, alcohol, sleep, stress, illness, breathing, time of night.",
                limits: "HRV is very personal: 30 ms can be normal for one person and low for another. Compare it only with your own range, never with other people.",
                sources: [
                    "Shaffer & Ginsberg 2017, Frontiers in Public Health: overview of HRV metrics and norms",
                    "Plews et al. 2013, Sports Medicine: using HRV trends to guide training",
                    "Pietilä et al. 2018, JMIR Mental Health: alcohol lowers HRV in the first hours of sleep, dose by dose",
                ]
            )
        case .respRate:
            MetricGuide(
                what: "Your average breaths per minute during sleep.",
                why: "It barely changes from night to night, so a change stands out. A rise is one of the earlier signs of a respiratory infection.",
                higher: "Possible causes: an oncoming illness (especially together with higher resting heart rate and skin temperature), alcohol, a hard training day, altitude, a blocked nose.",
                lower: "Usually harmless: calmer, deeper sleep.",
                affects: "Illness, alcohol, training load, altitude, nasal congestion, sleep position.",
                act: "Adults at rest usually breathe about 12-20 times a minute. A rise that lasts, together with fever or shortness of breath, is a reason to see a doctor.",
                limits: "Fitbit estimates breathing from small rhythmic changes in your heart rate, not from a chest sensor.",
                sources: [
                    "Natarajan et al. 2020, npj Digital Medicine: breathing rate and heart rate rose and HRV fell with COVID-19 (Fitbit data)",
                    "Miller et al. 2020, PLOS ONE: overnight breathing rate rose before COVID-19 symptoms (WHOOP data)",
                ]
            )
        case .spo2:
            MetricGuide(
                what: "How saturated your blood is with oxygen during sleep, estimated by light through the skin of your wrist.",
                why: "It shows whether your breathing keeps your blood well oxygenated at night.",
                higher: "Readings can't go above 100%, so a higher value isn't meaningful. Fine.",
                lower: "A slightly lower night happens with altitude, a cold, a blocked nose or a loose band. Repeatedly low nights can come with breathing pauses during sleep (sleep apnea).",
                affects: "Altitude, respiratory infections, sleep position, band fit, skin tone, cold hands.",
                act: "Healthy people usually read about 95-100%. Repeated nights below about 90%, especially with loud snoring, gasping or daytime sleepiness, are worth checking with a doctor.",
                limits: "Wrist readings are less precise than a finger clip. Use the trend, not one night.",
                sources: ["U.S. FDA 2021 safety communication: pulse oximeter accuracy and limitations"]
            )
        case .skinTemp:
            MetricGuide(
                what: "How much your skin temperature during sleep differs from your own baseline. It is not your body temperature; it is the change that matters.",
                why: "When your body temperature rises, for example at the start of an infection, wrist skin temperature usually rises too, sometimes before you notice symptoms.",
                higher: "Possible causes: an oncoming illness or fever, alcohol, a warm room or heavy duvet, late exercise or a late meal. In women it is also about 0.3 °C higher in the second half of the menstrual cycle.",
                lower: "Usually a cooler room, a lighter duvet or a looser band. On its own it isn't a health concern.",
                affects: "Room temperature, bedding, alcohol, illness, menstrual cycle, late exercise or meals, band fit.",
                act: "A rise of about +0.5 °C or more together with a higher resting heart rate or breathing rate is a good reason to rest. If you feel unwell, measure your temperature with a thermometer.",
                limits: "Skin temperature follows the room and your duvet as well as your body, so read it together with the other signals.",
                sources: [
                    "Smarr et al. 2020, Scientific Reports: wearable skin temperature tracked fever, often before symptoms",
                    "Maijala et al. 2019, BMC Women's Health: nightly skin temperature about 0.3 °C higher in the luteal phase",
                ]
            )
        case .hrZones:
            MetricGuide(
                what: "Five heart-rate bands, from easy (zone 1) to all-out (zone 5), calculated from your resting and maximum heart rate.",
                why: "Time spent in each band shows what kind of training you did: lots of easy time builds endurance, short time near the top builds speed and capacity.",
                higherTitle: "More time in high zones",
                higher: "Hard, high-intensity training. Very effective in small doses; needs good recovery afterwards.",
                lowerTitle: "More time in low zones",
                lower: "Easy, aerobic work. Builds endurance and is easy to recover from; most endurance training plans keep most of the time here.",
                affects: "Workout type and intensity, heat, dehydration, caffeine, fatigue (heart rate drifts up in long sessions).",
                limits: "Zones are only as good as your maximum heart rate. Without a measured value Zdrave estimates it from your age (208 − 0.7 × age), which can be off by 10 bpm or more.",
                sources: ["Tanaka et al. 2001, Journal of the American College of Cardiology: age-predicted maximum heart rate (208 − 0.7 × age)"]
            )
        case .hrr:
            MetricGuide(
                what: "How much your heart rate falls in the 2 minutes after a hard workout ends.",
                why: "A fast drop means your heart switches back to rest quickly, a sign of good fitness.",
                higherTitle: "Bigger drop",
                higher: "Good: your heart recovers quickly. It improves with regular training.",
                lowerTitle: "Smaller drop",
                lower: "Slower recovery: fatigue, dehydration, heat, illness, or simply a workout that didn't finish hard.",
                affects: "Fitness, how hard the workout ended, whether you kept moving afterwards, heat, fatigue.",
                limits: "Only measured after workouts that reached zone 4. Walking right after the workout makes the drop smaller.",
                sources: ["Cole et al. 1999, New England Journal of Medicine: slow heart-rate recovery after exercise is linked to higher mortality"]
            )

        // MARK: Daily scores
        case .recovery:
            MetricGuide(
                what: "A 0-100 readiness estimate from last night's HRV, resting heart rate, breathing rate, skin temperature and blood oxygen, each compared with your own normal.",
                why: "These overnight signals shift when your body is still dealing with hard training, short sleep, alcohol, stress or an oncoming illness. Together they help you decide how hard to push today.",
                higherTitle: "High (67-100)",
                higher: "Your overnight signals look better than usual. A good day for hard training or a demanding day.",
                lowerTitle: "Low (1-33)",
                lower: "One or more signals are off your normal, usually lower HRV or higher resting heart rate. Favour easy training, more sleep and no alcohol. If it stays low for several days, look for a cause: illness, stress or too much training.",
                affects: "Training load, sleep, alcohol (strong effect for a night or two), late heavy meals, illness, stress, heat, travel.",
                act: "A low score is not a diagnosis. Feeling ill plus several low days in a row is a reason to rest. Chest pain, fainting or breathlessness need a doctor whatever the score says.",
                limits: "The inputs and their direction follow published HRV-monitoring practice. The weights (55/20/10/10/5) and the 0-100 curve are Zdrave's own choice, not a validated clinical score.",
                sources: [
                    "Plews et al. 2013, Sports Medicine: using HRV trends to guide training",
                    "Shaffer & Ginsberg 2017, Frontiers in Public Health: overview of HRV metrics",
                ]
            )
        case .strain:
            MetricGuide(
                what: "How hard your heart worked today: every minute of heart rate weighted by zone, turned into a 0-100% scale (it can go above 100).",
                why: "Training helps only when load and recovery are in balance. Strain lets you compare days and spot when you do much more or less than usual.",
                higherTitle: "Above your target range",
                higher: "A hard day for your heart. That can be training, but heat, illness, caffeine or stress raise heart rate too. Plan recovery: sleep and an easier tomorrow, especially if Recovery drops.",
                lowerTitle: "Below your target range",
                lower: "A light day. Fine for recovering. If it stays low for weeks, fitness slowly declines.",
                affects: "Workouts, walking and stairs, heat, dehydration, caffeine, illness, emotional stress.",
                limits: "Zone-weighted heart-rate load follows Edwards' training-impulse method. The 0-100% curve and counting walking-level heart rate at half weight are Zdrave's choices. Anything that raises heart rate, not only exercise, counts.",
                sources: [
                    "Edwards 1993, The Heart Rate Monitor Book: zone-weighted training impulse",
                    "Banister et al. 1975: the training impulse (TRIMP) model",
                ]
            )
        case .targetStrain:
            MetricGuide(
                what: "A suggested strain range for today, based on your usual strain and how recovered you are.",
                why: "Hard days work best when you are recovered; easy days when you are not.",
                higherTitle: "Above the range",
                higher: "More load than today's recovery suggests. Fine now and then; done often, it digs a hole that sleep can't fill.",
                lowerTitle: "Below the range",
                lower: "Less than you could handle today. Good if you're tired or busy; on recovered days you could do more.",
                affects: "Your last 30 days of strain and the last few days of Recovery.",
                limits: "The way Recovery widens or narrows the range is Zdrave's own rule, not a published formula.",
                sources: []
            )
        case .stress:
            MetricGuide(
                what: "How activated your body seems while you are still: awake, it is how far your heart rate is above your calm level; asleep, it comes from heart-rate variability.",
                why: "Long stretches of high activation without movement often go with mental stress or poor recovery.",
                higherTitle: "High (50+)",
                higher: "Heart rate well above your calm level while you aren't moving: mental stress, caffeine, a big meal, heat, dehydration, alcohol or illness.",
                lowerTitle: "Calm (under 25)",
                lower: "Relaxed. Good for recovery.",
                affects: "Mental load, caffeine, meals, heat, dehydration, alcohol, illness, poor sleep.",
                limits: "Awake stress uses heart rate only, so it can't tell mental stress from coffee or digestion. The bands (25/50/75) are borrowed from Garmin's scale; the formula is Zdrave's. Treat it as a rough indicator.",
                sources: ["Shaffer & Ginsberg 2017, Frontiers in Public Health: heart rate and HRV as markers of autonomic activity"]
            )
        case .energyBank:
            MetricGuide(
                what: "A simulated battery: sleep, naps and calm rest charge it; being awake, stress and strain drain it.",
                why: "A rough picture of how your day went: did rest keep up with what you spent?",
                higherTitle: "High",
                higher: "You slept well and your day was balanced.",
                lowerTitle: "Low",
                lower: "A long or demanding day, short sleep, or a lot of stress. It normally falls during the day; what matters is whether it refills overnight.",
                affects: "Sleep length and quality, stress, exercise, how long you are awake.",
                limits: "This is a model with rates Zdrave chose, not a measurement. Known issue: minutes without watch data (charging, watch off) currently drain it too.",
                sources: ["No published model; the idea follows Garmin's Body Battery, the rates are Zdrave's own"]
            )
        case .virtualAge:
            MetricGuide(
                what: "An estimate of how old your habits make your body look: sleep, regularity, steps, cardio, strength training, resting heart rate, VO₂max and lean mass, each worth a capped number of years.",
                why: "It turns many habits into one number that moves when you change them.",
                higherTitle: "Older than your real age",
                higher: "Some habits are below the reference: often too little hard cardio, few steps, short or irregular sleep. The breakdown shows which ones.",
                lowerTitle: "Younger than your real age",
                lower: "Your habits beat the references on balance.",
                affects: "Your last 180 days of sleep, activity and resting heart rate, plus VO₂max and lean mass if you entered them.",
                limits: "Each habit's direction comes from large studies. The years per habit are Zdrave's estimates, and habits are added up as if they were independent, which they aren't. This is not a biological age test.",
                sources: [
                    "Zhang et al. 2016, CMAJ: resting heart rate and mortality",
                    "Cappuccio et al. 2010, Sleep: sleep duration and mortality",
                    "Windred et al. 2024, Sleep: sleep regularity and mortality",
                    "Paluch et al. 2022, Lancet Public Health: daily steps and mortality",
                    "WHO 2020 guidelines on physical activity",
                    "Momma et al. 2022, British Journal of Sports Medicine: muscle-strengthening activity and mortality",
                ]
            )
        case .pace:
            MetricGuide(
                what: "The same habits as Virtual Age, but the last 30 days compared with the last 180.",
                why: "It shows the direction you are moving in, faster than Virtual Age itself.",
                higherTitle: "Positive (ageing faster)",
                higher: "Your recent habits are worse than your longer-term average.",
                lowerTitle: "Negative (getting younger)",
                lower: "Your recent habits are better than your longer-term average.",
                affects: "Any change in sleep, activity or resting heart rate over the last month.",
                limits: "Same limits as Virtual Age: it describes habits, not biology.",
                sources: []
            )

        // MARK: Sleep
        case .timeAsleep:
            MetricGuide(
                what: "Time actually asleep in your main sleep, without the time awake in bed.",
                why: "Sleep duration is the best-studied sleep measure. Adults who regularly sleep less than 7 hours have more problems with mood, focus, metabolism and immunity.",
                higherTitle: "Above your goal",
                higher: "Good. A long night after short ones is normal catch-up. Regularly needing 10+ hours, or feeling unrefreshed after long sleep, is worth mentioning to a doctor.",
                lowerTitle: "Below your goal",
                lower: "Adds to sleep debt. An occasional short night is fine; regularly under 7 hours is the pattern to avoid.",
                affects: "Bedtime and alarm, caffeine after midday, alcohol, screens and light, room temperature, stress, illness.",
                act: "Enough hours but still exhausted, loud snoring or waking up gasping: talk to a doctor about sleep apnea.",
                limits: "Wrist trackers estimate total sleep fairly well but can count quiet time awake as sleep.",
                sources: [
                    "Watson et al. 2015, Sleep: AASM/SRS consensus, adults should sleep 7 or more hours",
                    "Hirshkowitz et al. 2015, Sleep Health: National Sleep Foundation duration recommendations",
                    "Chinoy et al. 2021, Sleep: consumer sleep trackers compared with lab sleep studies",
                ]
            )
        case .sleepScore:
            MetricGuide(
                what: "A 0-100 summary of last night: hours vs. your need, efficiency, awakenings, REM, deep sleep and heart-rate dip.",
                why: "A quick check of the night. The parts below it tell you what to change.",
                higherTitle: "Great (80+)",
                higher: "A good night on most parts.",
                lowerTitle: "Poor (under 60)",
                lower: "Look at which part pulled it down: usually short sleep or many awakenings.",
                affects: "Sleep length, alcohol, late meals, caffeine, stress, room temperature, noise.",
                limits: "The parts are standard sleep measures; their weights are Zdrave's choice. Known issue: the score reacts too little to short sleep (a 5-hour night can still score above 80), so check Time asleep too.",
                sources: ["Ohayon et al. 2004, Sleep: normal values for sleep stages and efficiency across ages"]
            )
        case .sleepNeed:
            MetricGuide(
                what: "How much sleep to aim for tonight: your baseline, plus part of your recent sleep debt, minus naps you took today.",
                why: "It turns your goal and your recent nights into one number and a bedtime.",
                higherTitle: "Above your baseline",
                higher: "You have sleep debt from recent short nights. A few earlier bedtimes pay it back.",
                lowerTitle: "Below your baseline",
                lower: "You napped today, so you need less at night.",
                affects: "Your sleep goal (Settings), your last 14 nights, today's naps, the catch-up limit (Settings).",
                limits: "Without a goal, the baseline is a population recommendation (8 h for adults), not a measurement of your own need. If you feel well on less, set your own goal in Settings.",
                sources: [
                    "Hirshkowitz et al. 2015, Sleep Health: National Sleep Foundation duration recommendations",
                    "Kitamura et al. 2016, Scientific Reports: optimal sleep duration and potential sleep debt",
                ]
            )
        case .sleepDebt:
            MetricGuide(
                what: "How much less than your baseline you sleep per night, on average over the last 14 nights. Naps count.",
                why: "In a lab study, the gap between how much sleep people needed and how much they usually slept tracked their daytime sleepiness more closely than their sleep time did.",
                higherTitle: "Debt",
                higher: "You sleep less than your baseline on most nights. Earlier bedtimes for a few nights bring it down; one long lie-in lowers the average only a little.",
                lowerTitle: "No debt",
                lower: "On average you sleep at least your baseline.",
                affects: "Your baseline (sleep goal) above all: with an 8-hour baseline, nights of 7 h 45 min give 15 minutes a night.",
                limits: "The study measured each person's own optimum in a sleep lab; Zdrave compares you with your sleep goal (or 8 h) instead, so the number is only as good as that baseline. Set a goal that matches how much sleep you actually need. The 14-night window follows the two weeks of home sleep the study measured.",
                sources: [
                    "Kitamura et al. 2016, Scientific Reports: potential sleep debt = optimal minus habitual nightly sleep; 1 h of it took about four days to recover",
                    "Van Dongen et al. 2003, Sleep: the cumulative cost of chronic sleep restriction",
                ]
            )
        case .fulfillment:
            MetricGuide(
                what: "Hours asleep divided by the sleep need set the evening before.",
                why: "It shows whether last night covered what you needed.",
                higherTitle: "100% or more",
                higher: "You got all the sleep you needed.",
                lowerTitle: "Under 100%",
                lower: "You slept less than you needed; the difference goes into sleep debt.",
                affects: "Sleep length and your sleep need (goal, debt, naps).",
                limits: "As good as the sleep need behind it, which starts from your goal or a population recommendation.",
                sources: []
            )
        case .bedtime:
            MetricGuide(
                what: "When to get into bed to get tonight's sleep need before your wake-up time.",
                why: "A regular bedtime is the simplest way to get enough sleep.",
                higherTitle: "Later than usual",
                higher: "You have no sleep debt or you napped.",
                lowerTitle: "Earlier than usual",
                lower: "You have sleep debt to pay back, or a high sleep goal. Time in bed is need ÷ efficiency + 15 minutes to fall asleep, so 8 h of sleep needs about 9 h 10 min.",
                affects: "Your sleep need, wake-up time (Settings or your usual weekday wake-up) and sleep efficiency.",
                limits: "The 15 minutes to fall asleep is a typical value, not measured for you.",
                sources: []
            )
        case .efficiency:
            MetricGuide(
                what: "The share of your time in bed that you actually spent asleep.",
                why: "Long stretches awake in bed make sleep lighter and less refreshing.",
                higherTitle: "High (85% or more)",
                higher: "Little time awake in bed, typical for good sleepers.",
                lowerTitle: "Low",
                lower: "A lot of time awake in bed: trouble falling asleep, waking at night, or simply staying in bed too long. A fixed wake-up time and getting up when you can't sleep usually help.",
                affects: "Caffeine, alcohol, noise, light, room temperature, stress, too much time in bed.",
                act: "Lying awake most nights for three months or more is insomnia. Cognitive behavioural therapy for insomnia (CBT-I) is the first-line treatment.",
                sources: [
                    "Ohayon et al. 2004, Sleep: normal sleep efficiency across ages",
                    "Qaseem et al. 2016, Annals of Internal Medicine: ACP guideline, CBT-I first for chronic insomnia",
                ]
            )
        case .continuity:
            MetricGuide(
                what: "How often you woke up per hour of sleep.",
                why: "Broken sleep is less restorative even when the total hours look fine.",
                higherTitle: "Many awakenings",
                higher: "Fragmented sleep: alcohol, noise, a warm room, pain, needing the toilet, or breathing problems.",
                lowerTitle: "Few awakenings",
                lower: "Continuous sleep. Good.",
                affects: "Alcohol, noise, room temperature, late fluids, pain, stress, breathing.",
                act: "Many awakenings with loud snoring or daytime sleepiness: ask a doctor about sleep apnea.",
                limits: "Very short awakenings are hard to detect from the wrist.",
                sources: []
            )
        case .rem:
            MetricGuide(
                what: "Dreaming sleep. Most of it comes in the second half of the night.",
                why: "It is linked to emotional processing and memory.",
                higherTitle: "More than usual",
                higher: "Often a rebound after short nights or a night with alcohol.",
                lowerTitle: "Less than usual",
                lower: "Usually a short night (an early alarm cuts mostly REM), alcohol, or some medications, for example many antidepressants.",
                affects: "Sleep length, alcohol, medications, stress.",
                limits: "Wrist trackers estimate stages from movement and heart rate; agreement with lab sleep studies is moderate. Trust the trend, not one night.",
                sources: [
                    "Ohayon et al. 2004, Sleep: normal stage percentages across ages",
                    "Chinoy et al. 2021, Sleep: consumer sleep trackers compared with lab sleep studies",
                ]
            )
        case .deep:
            MetricGuide(
                what: "Slow-wave sleep, the deepest stage. Most of it comes in the first half of the night.",
                why: "It is the most restorative stage for the body.",
                higherTitle: "More than usual",
                higher: "Often after sleep loss or a very active day.",
                lowerTitle: "Less than usual",
                lower: "It declines naturally with age. Alcohol, late caffeine and a warm room can also reduce it.",
                affects: "Age, prior sleep loss, alcohol, caffeine, room temperature.",
                limits: "Wrist trackers estimate stages from movement and heart rate; agreement with lab sleep studies is moderate. Trust the trend, not one night.",
                sources: [
                    "Ohayon et al. 2004, Sleep: normal stage percentages across ages",
                    "Chinoy et al. 2021, Sleep: consumer sleep trackers compared with lab sleep studies",
                ]
            )
        case .hrDip:
            MetricGuide(
                what: "How much lower your average heart rate is asleep than awake.",
                why: "Heart rate normally falls at night as the body switches to rest.",
                higherTitle: "Big dip",
                higher: "A restful night.",
                lowerTitle: "Small dip",
                lower: "Often alcohol, a late heavy meal, late exercise, illness or stress.",
                affects: "Alcohol, meal timing, exercise timing, illness, stress, room temperature.",
                limits: "Zdrave's daytime average includes workouts, so active days make the dip look bigger.",
                sources: []
            )
        default:
            nil
        }
    }
}

/// The sections of a guide. `level` highlights the case that applies right now.
struct MetricGuideView: View {
    let guide: MetricGuide
    var level: MetricLevel?
    var levelContext = "Now"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("What it is", guide.what)
            section("Why it matters", guide.why)
            if level == .normal {
                Label("\(levelContext): inside your normal range.", systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.recoveryHigh)
            }
            caseBlock(guide.higherTitle, guide.higher, symbol: "arrow.up", current: level == .higher)
            caseBlock(guide.lowerTitle, guide.lower, symbol: "arrow.down", current: level == .lower)
            section("What moves it", guide.affects)
            if let act = guide.act {
                VStack(alignment: .leading, spacing: 4) {
                    Label("When to act", systemImage: "stethoscope").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.recoveryMid)
                    Text(act).font(.footnote).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let limits = guide.limits { section("Limits", limits) }
            if !guide.sources.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sources").font(.caption.weight(.semibold)).foregroundStyle(Theme.textTertiary)
                    ForEach(guide.sources, id: \.self) { Text("• \($0)").font(.caption2).foregroundStyle(Theme.textTertiary) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(text).font(.footnote).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func caseBlock(_ title: String, _ text: String, symbol: String, current: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.caption.weight(.bold))
                Text(title).font(.subheadline.weight(.semibold))
                if current {
                    Text(levelContext.uppercased()).font(.caption2.weight(.bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Theme.recoveryMid.opacity(0.25)))
                        .foregroundStyle(Theme.recoveryMid)
                }
            }
            Text(text).font(.footnote).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(current ? Theme.recoveryMid.opacity(0.10) : Theme.cardRaised))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(current ? Theme.recoveryMid.opacity(0.5) : Color.clear, lineWidth: 1))
    }
}

/// "About <metric>" card for the bottom of a detail screen.
struct MetricGuideCard: View {
    let term: GlossaryTerm
    var level: MetricLevel?
    var levelContext = "Now"

    var body: some View {
        if let guide = term.guide {
            VStack(alignment: .leading, spacing: 14) {
                SectionLabel(text: "About \(term.title)")
                MetricGuideView(guide: guide, level: level, levelContext: levelContext)
            }
            .zdraveCard()
        }
    }
}

extension MetricLevel {
    /// Where a value sits against a low-high band (nil band = unknown).
    static func of(_ value: Double?, low: Double?, high: Double?) -> MetricLevel? {
        guard let value, let low, let high else { return nil }
        return value > high ? .higher : value < low ? .lower : .normal
    }
}
