//
//  ContentView.swift
//  rerun
//
//  Created by Sahajdeep Chhabra on 2026-12-20.
//

import CoreText
import SwiftUI

struct ContentView: View {
    @AppStorage("rehearsalProfile") private var savedProfile: Data?
    @State private var answers = RehearsalProfile()
    @State private var showingPro = false

    var body: some View {
        if let savedProfile, let profile = try? JSONDecoder().decode(RehearsalProfile.self, from: savedProfile) {
            HomeView(profile: Binding(get: { profile }, set: saveProfile))
        } else {
            OnboardingFlow(answers: $answers) {
                showingPro = true
            }
            .sheet(isPresented: $showingPro, onDismiss: finishOnboarding) {
                ProPlaceholder()
            }
        }
    }

    private func finishOnboarding() {
        answers.name = answers.trimmedName
        saveProfile(answers)
    }

    private func saveProfile(_ profile: RehearsalProfile) {
        if let data = try? JSONEncoder().encode(profile) { savedProfile = data }
    }

    private static let registerFont: Void = {
        if let url = Bundle.main.url(forResource: "Inter", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    init() {
        _ = Self.registerFont
    }
}

private struct OnboardingFlow: View {
    @Binding var answers: RehearsalProfile
    let showPro: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var questionsOnly = false
    @State private var position = ScrollPosition(idType: Page.self)
    @State private var showingGuide = false
    @State private var swipeFeedback = false

    private nonisolated enum Page: Hashable, Sendable { case welcome, guide, questions }

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let insets = geometry.safeAreaInsets
            ScrollView {
                VStack(spacing: 0) {
                    if !questionsOnly {
                        Welcome(width: geometry.size.width, height: height) { go(to: .guide) }
                            .frame(maxWidth: .infinity)
                            .padding(.top, insets.top)
                            .padding(.bottom, insets.bottom)
                            .background { WelcomeBackground() }
                            .id(Page.welcome)

                        RehearsalGuide(height: height) { go(to: .questions) }
                            .frame(maxWidth: .infinity, minHeight: height)
                            .padding(.top, insets.top)
                            .padding(.bottom, insets.bottom)
                            .background(Color.paper)
                            .id(Page.guide)
                    }

                    ProfileQuestions(answers: $answers, height: height, showPro: showPro)
                        .frame(maxWidth: .infinity, minHeight: height)
                        .padding(.top, insets.top)
                        .padding(.bottom, insets.bottom)
                        .background(Color.paper)
                        .id(Page.questions)
                }
                .scrollTargetLayout(isEnabled: !questionsOnly)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
            .scrollPosition($position)
            .onScrollPhaseChange { _, phase in
                if !questionsOnly && phase == .interacting {
                    swipeFeedback.toggle()
                }
                // Retire the swipeable pages only after the name page has settled.
                if phase == .idle && position.viewID(type: Page.self) == .questions {
                    questionsOnly = true
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: swipeFeedback)
            .onScrollGeometryChange(for: Bool.self) { scroll in
                scroll.contentOffset.y >= scroll.containerSize.height - insets.top / 2
            } action: { _, guide in
                showingGuide = guide
            }
            .background((questionsOnly || showingGuide ? Color.paper : Color.stage).ignoresSafeArea())
            .ignoresSafeArea(.container, edges: .vertical)
        }
        .preferredColorScheme(questionsOnly || showingGuide ? .light : .dark)
    }

    private func go(to page: Page) {
        if reduceMotion && page == .questions {
            questionsOnly = true
            return
        }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) {
            position.scrollTo(id: page, anchor: .top)
        }
    }
}

extension Color {
    static let stage = Color(red: 0, green: 0.37, blue: 0.87)
    static let paper = Color(red: 1, green: 0.968, blue: 0.9)
    static let ink = Color(red: 0.04, green: 0.12, blue: 0.23)
}

struct Wordmark: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "backward.fill")
                .font(.system(size: 21))
            Text("RERUN")
                .font(.custom("Inter-Regular_Medium", fixedSize: 25))
                .tracking(-0.85)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rerun")
    }
}

private struct SwipePrompt: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    let showsLabel: Bool
    var revealed = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 23))
                    .keyframeAnimator(initialValue: CGFloat.zero, repeating: revealed && visible && !reduceMotion) { [reduceMotion] arrow, y in
                        arrow.offset(y: reduceMotion ? 0 : y)
                    } keyframes: { _ in
                        CubicKeyframe(-9, duration: 0.36)
                        SpringKeyframe(0, duration: 0.52, spring: .bouncy)
                        LinearKeyframe(0, duration: 1.05)
                    }
                if showsLabel {
                    Text("Swipe up to continue")
                        .font(.system(.body, design: .monospaced))
                }
            }
            .padding(.vertical, showsLabel ? 12 : 8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsLabel ? "How it works" : "Continue to questions")
        .accessibilityHidden(!revealed)
        .allowsHitTesting(revealed)
        .opacity(revealed ? 1 : 0)
        .animation(.easeOut(duration: 0.3), value: revealed)
        .onScrollVisibilityChange { visible = $0 }
    }
}

private struct Welcome: View {
    let width: CGFloat
    let height: CGFloat
    let openGuide: () -> Void
    @State private var hasLooped = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Wordmark()
                .frame(height: 60)

            Spacer(minLength: 24)
            WelcomeReel(titleSize: min(74, (width - 48) * 0.148), hasLooped: $hasLooped)
            Spacer(minLength: 28)

            SwipePrompt(showsLabel: true, revealed: hasLooped, action: openGuide)
                .padding(.bottom, 8)
        }
        .foregroundStyle(Color.paper)
        .padding(.horizontal, 24)
        .frame(maxWidth: 560, minHeight: height)
    }
}

private struct WelcomeReel: View {
    let titleSize: CGFloat
    @Binding var hasLooped: Bool

    private static let phrases = [
        "Rehearse with\nthe entire cast.",
        "Whenever\nyou want.",
        "All by yourself."
    ]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    @State private var current = 0

    var body: some View {
        let playing = visible && scenePhase == .active
        ZStack(alignment: .leading) {
            ForEach(Self.phrases.indices, id: \.self) { index in
                let outgoing = (index + 1) % Self.phrases.count == current
                let position: CGFloat = index == current ? 0 : (outgoing ? -1 : 1)
                // Reset the hidden phrase below the reel without animating it through the center.
                Text(Self.phrases[index])
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(ReelPose(position: position, travel: reduceMotion ? 0 : titleSize * 2.5))
                    .transaction { if position > 0 { $0.animation = nil } }
            }
        }
        .font(.custom("Inter-Regular_Medium", size: titleSize, relativeTo: .largeTitle))
        .tracking(-titleSize * 0.018)
        .multilineTextAlignment(.leading)
        .padding(.vertical, titleSize * 0.5)
        .drawingGroup()
        .mask {
            LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.1),
                .init(color: .black, location: 0.9), .init(color: .clear, location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rehearse with the entire cast. Whenever you want. All by yourself.")
        .accessibilityAddTraits(.isHeader)
        .onScrollVisibilityChange(threshold: 0.5) { visible = $0 }
        .task(id: playing) {
            guard playing else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
                let next = (current + 1) % Self.phrases.count
                withAnimation(.easeInOut(duration: reduceMotion ? 0.25 : 0.5)) {
                    current = next
                } completion: {
                    if next == 0 { hasLooped = true }
                }
            }
        }
    }

    private struct ReelPose: ViewModifier, Animatable {
        var position: CGFloat
        let travel: CGFloat

        var animatableData: CGFloat {
            get { position }
            set { position = newValue }
        }

        func body(content: Content) -> some View {
            content
                .rotation3DEffect(.degrees(travel == 0 ? 0 : -68 * position), axis: (1, 0, 0), perspective: 0.1)
                .offset(y: position * travel)
                .opacity(max(0, 1 - abs(Double(position)) * (travel == 0 ? 2 : 1)))
        }
    }
}

private struct WelcomeBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .body) private var textInset: CGFloat = 158
    @State private var visible = true
    @State private var start = Date.now

    var body: some View {
        let paused = reduceMotion || !visible || scenePhase != .active
        TimelineView(.animation(minimumInterval: 1 / 60, paused: paused)) { timeline in
            let elapsed = reduceMotion ? 0 : timeline.date.timeIntervalSince(start)
            let cycle = elapsed.truncatingRemainder(dividingBy: 12) / 12
            Color.stage.colorEffect(ShaderLibrary.welcomeField(
                .boundingRect,
                .float((cycle + 0.5) * 2 * .pi),
                .float(textInset)
            ))
        }
        .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct RehearsalGuide: View {
    let height: CGFloat
    let continueToQuestions: () -> Void

    private static let steps: [(figure: ManualDrawing.Figure, instruction: String)] = [
        (.upload, "Upload your script."),
        (.analyze, "Rerun’s AI identifies who says each line."),
        (.voice, "Each role gets a voice that matches the emotion of the scene."),
        (.role, "Choose your role."),
        (.rehearse, "Rehearsal starts. Listen for your cue and say your line.")
    ]

    var body: some View {
        let compact = height < 710
        let rowHeight = max(0, (height - 120) / CGFloat(Self.steps.count) - 1)
        VStack(spacing: 0) {
            Text("How it works")
                .font(.custom("Inter-Regular_Medium", size: 26, relativeTo: .title2))
                .tracking(-0.8)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            ForEach(Self.steps.indices, id: \.self) { index in
                let step = Self.steps[index]
                Rectangle().fill(Color.stage.opacity(0.35)).frame(height: 1)
                HStack(spacing: compact ? 16 : 20) {
                    ManualDrawing(figure: step.figure)
                        .frame(width: min(100, max(64, height * 0.12)), height: compact ? 64 : 82)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("STEP \(index + 1)")
                            .font(.system(.caption, design: .monospaced, weight: .medium))
                            .tracking(1)
                            .foregroundStyle(Color.stage)
                        Text(step.instruction)
                            .font(.custom("Inter-Regular_Medium", size: compact ? 17 : 19, relativeTo: .body))
                            .tracking(-0.38)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, height < 600 ? 2 : (compact ? 6 : 10))
                .frame(minHeight: min(168, rowHeight))
                .accessibilityElement(children: .combine)
            }
            SwipePrompt(showsLabel: false, action: continueToQuestions)
                .foregroundStyle(Color.stage)
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .frame(maxWidth: 600)
    }
}

#Preview {
    ContentView()
}
