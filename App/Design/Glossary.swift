import SwiftUI
import ZdraveCore

/// Plain-language definitions for every number in the app. `short` sits under the value; `long` opens from ⓘ.
enum GlossaryTerm: String, CaseIterable, Identifiable {
    case recovery, strain, targetStrain, activeStrain, passiveStrain, load, lightActivity, hrZones, hrr
    case sleepScore, sleepNeed, sleepDebt, sleepBank, fulfillment, bedtime, efficiency, continuity, rem, deep, hrDip
    case hrv, rhr, respRate, spo2, skinTemp, baseline, zScore, weight, points, calibrating
    case stress, calmHR, energyBank, virtualAge, pace
    case heartRate, timeAsleep

    var id: String { rawValue }

    /// Maps engine term keys (ScoreResult.terms) to glossary entries.
    static func forKey(_ key: String) -> GlossaryTerm? {
        switch key {
        case "hrv": .hrv
        case "rhr": .rhr
        case "respRate": .respRate
        case "spo2": .spo2
        case "temperature": .skinTemp
        case "sufficiency": .fulfillment
        case "efficiency": .efficiency
        case "continuity": .continuity
        case "rem": .rem
        case "deep": .deep
        case "hrDip": .hrDip
        case "recharged", "drained", "recovery", "start": .energyBank
        case "debt": .sleepDebt
        case "light": .lightActivity
        case "calmHR": .calmHR
        default: nil
        }
    }

    var title: String {
        switch self {
        case .recovery: "Recovery"
        case .strain: "Strain"
        case .targetStrain: "Target strain"
        case .activeStrain: "Active strain"
        case .passiveStrain: "Passive strain"
        case .load: "Load"
        case .lightActivity: "Light activity"
        case .hrZones: "Heart-rate zones"
        case .hrr: "Heart-rate recovery"
        case .sleepScore: "Sleep score"
        case .sleepNeed: "Sleep needed"
        case .sleepDebt: "Sleep debt"
        case .sleepBank: "Sleep bank"
        case .fulfillment: "Fulfillment"
        case .bedtime: "Bedtime"
        case .efficiency: "Sleep efficiency"
        case .continuity: "Awakenings per hour"
        case .rem: "REM sleep"
        case .deep: "Deep sleep"
        case .hrDip: "Heart-rate dip"
        case .hrv: "HRV (heart-rate variability)"
        case .rhr: "Resting heart rate"
        case .respRate: "Respiratory rate"
        case .spo2: "Blood oxygen (SpO₂)"
        case .skinTemp: "Skin temperature"
        case .baseline: "Baseline"
        case .zScore: "z-score"
        case .weight: "Weight (w)"
        case .points: "Points (pts)"
        case .calibrating: "Calibrating"
        case .stress: "Stress"
        case .calmHR: "Calm heart rate"
        case .energyBank: "Energy Bank"
        case .virtualAge: "Virtual age"
        case .pace: "Pace of aging"
        case .heartRate: "Heart rate"
        case .timeAsleep: "Time asleep"
        }
    }

    /// One line, shown under the number.
    var short: String {
        switch self {
        case .recovery: "How ready your body is today, from last night's vitals vs. your normal."
        case .strain: "How hard your heart worked today. 0% = resting all day, 100% = a very hard day."
        case .targetStrain: "How much strain fits today, given how recovered you are."
        case .activeStrain: "Strain from logged workouts."
        case .passiveStrain: "Strain from everything else: walking, stairs, a busy day."
        case .load: "Minutes × zone weight. The raw number behind Strain."
        case .lightActivity: "Walking-level heart rate, counted at half weight."
        case .hrZones: "Heart-rate bands from easy (zone 1) to all-out (zone 5)."
        case .hrr: "How fast your heart rate drops 2 minutes after a hard workout. Bigger = fitter."
        case .sleepScore: "How good last night's sleep was, 0-100."
        case .sleepNeed: "How much sleep your body needs tonight."
        case .sleepDebt: "How much less than your baseline you sleep per night, on average over the last 14 nights."
        case .sleepBank: "Last night's sleep minus your baseline. Below zero adds to sleep debt."
        case .fulfillment: "Sleep you got as a share of the sleep you needed."
        case .bedtime: "When to get into bed to get tonight's sleep before your usual wake-up."
        case .efficiency: "Share of time in bed actually spent asleep."
        case .continuity: "How often you woke up per hour of sleep. Lower is better."
        case .rem: "Dreaming sleep - memory and mood. About 20-25% is typical."
        case .deep: "Slow-wave sleep - physical repair. About 13-23% is typical."
        case .hrDip: "How much lower your heart rate is asleep than awake. Bigger = more restful."
        case .hrv: "Tiny variations between heartbeats. Higher than your normal = well recovered."
        case .rhr: "Your lowest steady heart rate, measured overnight. Lower than your normal = good."
        case .respRate: "Breaths per minute during sleep. A rise can mean strain or illness."
        case .spo2: "Oxygen in your blood during sleep. Usually 95-100%."
        case .skinTemp: "Skin temperature during sleep. A rise above your normal can signal illness."
        case .baseline: "Your personal normal: an average of your last ~30 nights."
        case .zScore: "How unusual a value is for you: 0 = your normal, ±1 = a typical swing, ±2 = rare."
        case .weight: "How much this input counts in the score. Weights add up to 1."
        case .points: "How many points this input added to (+) or took from (−) the score."
        case .calibrating: "Still learning your normal - not enough history yet."
        case .stress: "How activated your body was while still, from heart rate vs. your calm level."
        case .calmHR: "Your heart rate when awake, still and relaxed."
        case .energyBank: "How much energy you have left: charged by sleep and rest, drained by the day."
        case .virtualAge: "How old your habits make your body look, vs. your real age."
        case .pace: "Whether the last 30 days are making you younger or older than your 6-month picture."
        case .heartRate: "How fast your heart beats, minute by minute."
        case .timeAsleep: "Time actually asleep, without the time awake in bed."
        }
    }

    /// The full explanation behind ⓘ.
    var long: String {
        switch self {
        case .recovery:
            "Recovery compares last night's heart-rate variability (55% of the score), resting heart rate (20%), breathing rate (10%), skin temperature (10%) and blood oxygen (5%) with your own baseline. Better than your normal pushes it up, worse pulls it down. Your average night lands around 62.\n\n67-100 green: ready for hard effort.\n34-66 yellow: moderate effort is fine.\n1-33 red: favour rest and sleep."
        case .strain:
            "Every minute of heart rate gets a weight by zone: resting 0, light activity 0.5, zone 1 = 1 ... zone 5 = 5. Adding them up gives the day's load. Strain turns load into a 0-100% scale that gets harder to raise the higher you go, so doubling your effort doesn't double the number. 100% is a very hard day; it can go above 100.\n\nTypical for you: about 30-50% on a normal day."
        case .targetStrain:
            "The range starts from your usual strain over the last 30 days. It moves up when you're well recovered (and have been for the last few days) and down when you're not. Landing inside the range builds fitness without digging a hole you can't sleep off."
        case .activeStrain:
            "The part of today's strain that happened during workouts logged by your Fitbit. Because the strain curve isn't linear, active + passive are split in proportion to load."
        case .passiveStrain:
            "The part of today's strain outside workouts: walking around, stairs, commuting, being on your feet. On most days this is the bigger part."
        case .load:
            "The raw sum behind Strain: each minute counts its zone weight (light 0.5, zone 1 = 1 ... zone 5 = 5). 60 minutes in zone 2 = load 120. Strain = 100 · ln(1 + load/30) / ln(1 + 400/30)."
        case .lightActivity:
            "Heart rate above about a quarter of your heart-rate reserve but below zone 1 - typically brisk walking or chores. It counts at half weight so an active day on your feet shows up as strain."
        case .hrZones:
            "Zones split your heart-rate range into five bands. With heart-rate reserve (default), zone 1 starts at resting HR + 50% of (max − resting) and each zone adds 10%. You can switch to % of max HR, lactate threshold or custom zones in Settings."
        case .hrr:
            "Peak heart rate at the end of a workout minus your heart rate 2 minutes later. Only measured for workouts that reached zone 4. A drop above about 20 bpm is good; it improves as you get fitter."
        case .sleepScore:
            "Six parts: hours vs. what you needed (35%), efficiency (15%), awakenings (10%), REM (12%), deep sleep (12%) and heart-rate dip (16%). Each part is scored 0-100 and weighted. 80+ is a great night."
        case .sleepNeed:
            "Your baseline plus part of your sleep debt, minus naps you took today. The baseline is your sleep goal from Settings; without one it is the middle of the National Sleep Foundation's recommended range for your age (8 h from the 7-9 h range for adults; the NSF gives only the range, the middle is Zdrave's choice). Up to the catch-up limit from Settings (30 min by default) of your sleep debt is added. Exercise, HRV and skin temperature do not change the number: there is no published way to turn them into minutes of sleep."
        case .sleepDebt:
            "Your baseline minus the sleep you got (naps count), averaged over the last 14 nights that have data, in minutes per night. It never goes below zero. This is the \"potential sleep debt\" of Kitamura et al. 2016: in that study the gap tracked daytime sleepiness more closely than sleep time itself, and 1 h of it took about four days of longer sleep to recover. The study measured each person's own optimum in a sleep lab; Zdrave uses your sleep goal (or 8 h) instead."
        case .sleepBank:
            "Sleep you got minus your baseline (minus that day's naps). Positive pays back sleep debt, negative adds to it."
        case .fulfillment:
            "Hours asleep divided by the sleep need set the evening before. 100% = you got all of it."
        case .bedtime:
            "Your wake-up time minus the time in bed you need for tonight's sleep, minus 15 minutes to fall asleep. Time in bed is the sleep need divided by your usual sleep efficiency, because nobody sleeps 100% of the night: at 90% efficiency, 8 h of sleep takes 8 h 53 min in bed. Rounded to 5 minutes."
        case .efficiency:
            "Minutes asleep divided by minutes in bed. 92% or more scores full marks; below 75% scores zero."
        case .continuity:
            "Short and longer awakenings per hour asleep. 1 per hour or fewer scores full marks; 5 or more scores zero."
        case .rem:
            "REM is the dreaming stage, important for memory and mood. 20% of your sleep or more scores full marks."
        case .deep:
            "Deep (slow-wave) sleep is when the body repairs. 15% of your sleep or more scores full marks."
        case .hrDip:
            "1 − (average heart rate asleep ÷ average heart rate the day before). A dip of 15% or more scores full marks. A small dip often follows alcohol, late meals or stress."
        case .hrv:
            "Measured by your Fitbit Air as RMSSD during sleep. It's very personal - 30 ms can be great for one person and low for another - so Zdrave only compares it with your own baseline (on a log scale). It's the biggest input to Recovery."
        case .rhr:
            "Fitbit's daily resting heart rate. A few beats above your normal often means fatigue, stress, alcohol or illness."
        case .respRate:
            "Average breaths per minute during your main sleep. It's very stable night to night, so a rise of 1+ breath is meaningful."
        case .spo2:
            "Average blood-oxygen saturation measured during sleep. Drops below your normal can come with altitude, congestion or poor breathing at night."
        case .skinTemp:
            "Nightly skin temperature from the Fitbit Air, compared with Fitbit's own baseline for you. Only a rise above your normal counts against Recovery (a cooler night earns no bonus). +0.5 °C or more shows an illness hint on the Sleep screen; it does not change your sleep need."
        case .baseline:
            "Your normal for each signal: a weighted average of the last ~30 nights (recent nights count more) and the typical spread over 60 nights. Every score compares today with this, never with population averages."
        case .zScore:
            "(today − your baseline) ÷ your typical day-to-day spread. 0 means a normal day for you, +1 / −1 is a usual swing, beyond ±2 is rare. Values are capped at ±3 so one odd night can't dominate."
        case .weight:
            "The share each input has in the formula. When an input is missing, the others are re-weighted so they still add up to 1."
        case .points:
            "How far each input moved the score away from your average. All the points together equal the gap between today's score and your average."
        case .calibrating:
            "Zdrave needs a few nights (Recovery: 4) to learn your normal before showing a score. Stress and Energy Bank personalise over about 30 days."
        case .stress:
            "While you're awake and still, stress = how far your heart rate is above your calm level, relative to your heart-rate range. Minutes with steps or workouts are left out, because movement raises heart rate too. During sleep it comes from heart-rate variability. 0-25 calm, 25-50 balanced, 50-75 elevated, 75+ high."
        case .calmHR:
            "The 10th percentile of your heart rate when awake, still and not right after a workout, over the last 14 days. Stress measures how far you are above it."
        case .energyBank:
            "A battery simulated minute by minute. Sleep, naps and calm still moments recharge it; being awake, stress and strain drain it. Charging slows down near full and draining slows down near empty. At wake-up it's anchored halfway to your Recovery score."
        case .virtualAge:
            "Nine habits, each worth a capped number of years vs. an evidence-based reference over 180 days: sleep duration and regularity, steps, moderate and hard cardio, strength training, resting heart rate, VO₂max and lean mass. Missing data counts as 0. Same model as your Scriptable widget."
        case .pace:
            "The same nine habits over the last 30 days compared with the last 180. Negative = your recent habits are better than your longer-term average (improving)."
        case .heartRate:
            "Minute-by-minute heart rate from your Fitbit. The day's low-high range, the time in each heart-rate zone and your resting heart rate come from it."
        case .timeAsleep:
            "Minutes asleep in your main sleep, as Fitbit scores them: time in bed minus the minutes it detected you awake. Naps are counted separately."
        }
    }
}

/// ⓘ button that opens the full definition in a sheet.
struct InfoButton: View {
    let term: GlossaryTerm
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            Image(systemName: "info.circle").font(.footnote).foregroundStyle(Theme.textTertiary)
                .padding(4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $shown) { DefinitionSheet(term: term).presentationDetents([.medium, .large]) }
    }
}

struct DefinitionSheet: View {
    let term: GlossaryTerm
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(term.title).font(.title2.weight(.bold))
                Text(term.short).font(.headline).foregroundStyle(Theme.energy)
                if let guide = term.guide {
                    MetricGuideView(guide: guide)
                    Divider().overlay(Theme.hairline)
                    Text("How Zdrave calculates it").font(.subheadline.weight(.semibold))
                }
                Text(term.long).font(term.guide == nil ? .body : .footnote).foregroundStyle(Theme.textSecondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.card.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}

/// A stat with its value, label, ⓘ and the one-line definition underneath.
struct DefinedStat: View {
    let term: GlossaryTerm
    let value: String
    var label: String?
    var color: Color = Theme.textPrimary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(Theme.numeral(20)).foregroundStyle(color)
            HStack(spacing: 2) {
                Text(label ?? term.title).font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                InfoButton(term: term)
            }
            Text(term.short).font(.caption2).foregroundStyle(Theme.textTertiary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A "what is this" line with ⓘ, for the top of every detail screen.
struct DefinitionLine: View {
    let term: GlossaryTerm
    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            Text(term.short).font(.footnote).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
            InfoButton(term: term)
        }
    }
}

/// Settings → Glossary: every term in one place.
struct GlossaryView: View {
    var body: some View {
        List(GlossaryTerm.allCases) { term in
            NavigationLink {
                DefinitionSheet(term: term).navigationTitle(term.title).navigationBarTitleDisplayMode(.inline)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(term.title).font(.subheadline.weight(.semibold))
                    Text(term.short).font(.caption).foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Glossary")
    }
}
