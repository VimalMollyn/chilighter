import SwiftUI

/// The introduction a first-time user gets, one step at a time (the
/// website's Settings page in its walk-through form: body.ob, data-step,
/// OB_STEPS in apps/chi27.py): what the app is for, finding yourself, your
/// keywords. Its own header (back a step, three dots, Skip) and one button at
/// the foot. Finishing or skipping it stores a profile (that is how the app
/// knows it has been seen) and closes it; someone new who leaves half-way has
/// nothing stored.
///
/// For pictures: -obStep you|keywords opens it at that step.
struct OnboardingView: View {
    @Environment(UserStore.self) private var user
    @Environment(Program.self) private var program
    @Environment(Router.self) private var router
    @State private var model: SettingsModel?
    @State private var demo: (user: UserStore, clock: SimClock, router: Router)?

    var body: some View {
        Group {
            if let model { OnboardingPage(model: model, demo: demo, close: close) } else { Theme.page }
        }
        .background(Theme.page.ignoresSafeArea())
        .onAppear {
            guard model == nil else { return }
            let m = SettingsModel(user: user, program: program, onboarding: true)
            switch UserDefaults.standard.string(forKey: "obStep") {
            case "you": m.go(.you)
            case "keywords": m.go(.keywords)
            default: break
            }
            model = m
            if let d = program.loadDemo() {
                demo = (UserStore(demo: d.scoresByID), SimClock(fixed: WallTime(d.now)), Router())
            }
        }
    }

    private func close() {
        router.showIntroduction = false
    }
}

private struct OnboardingPage: View {
    @Bindable var model: SettingsModel
    let demo: (user: UserStore, clock: SimClock, router: Router)?
    let close: () -> Void
    @Environment(Program.self) private var program

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 700
            VStack(spacing: 0) {
                header
                ScrollView {
                    content(wide: wide, height: geo.size.height)
                        .frame(maxWidth: geo.size.width >= 1000 ? 760 : .infinity)
                        .padding(.horizontal, Theme.pageMargin)
                        .padding(.top, 12)
                        .padding(.bottom, 24)
                        .frame(maxWidth: .infinity)
                }
                .id(model.step)          // (each step opens at its top)
                .scrollDismissesKeyboard(.interactively)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { foot }
        }
        .background(Theme.page.ignoresSafeArea())
    }

    // MARK: Header: back a step, where we are, skip

    private var header: some View {
        ZStack {
            HStack {
                Button { model.back() } label: {
                    HStack(spacing: 4) {
                        BackChevron().stroke(style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                            .frame(width: 11, height: 19)
                        Text("Back").font(.system(size: 16, weight: .medium))
                    }
                    .foregroundStyle(Theme.blue)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // (still takes its place on the first step, so the dots stay centred)
                .opacity(model.step == .intro ? 0 : 1)
                .disabled(model.step == .intro)
                Spacer()
                Button {
                    model.finish()
                    close()
                } label: {
                    Text("Skip").font(.system(size: 16)).foregroundStyle(Theme.blue)
                        .padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 7) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(i == model.step.rawValue ? Theme.text : Theme.chevron).frame(width: 7, height: 7)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Theme.page.opacity(0.92).ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    // MARK: The steps

    @ViewBuilder
    private func content(wide: Bool, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.step {
            case .intro:
                VStack(alignment: .leading, spacing: 0) {
                    head("Helping you navigate CHI",
                         "The CHI program has grown to thousands of papers, posters, workshops, meetups, and more. "
                         + "This app helps you find content relevant to you.", wide: wide)
                    if let demo {
                        OnboardingDemo(program: program, demoUser: demo.user, demoClock: demo.clock, demoRouter: demo.router,
                                       wide: wide, maxHeight: height)
                            .padding(.top, 16)
                    }
                }
            case .you:
                head("Find yourself", "Search for your name and we\u{2019}ll make keywords from your papers.", wide: wide)
                FindYourselfCard(model: model, onboarding: true)
                VStack(alignment: .leading, spacing: 0) {
                    if !model.orcidOpen {
                        link("Use my ORCID iD instead") { model.orcidOpen = true }
                    }
                    link("No papers yet? Add keywords yourself") { model.go(.keywords) }
                }
                .padding(.horizontal, 6)
                note("Your keywords and scores stay on this device. Looking yourself up sends your name or "
                     + "ORCID iD from your device to OpenAlex, a public index of research papers.")
            case .keywords:
                head("Your keywords", "We\u{2019}ll color code the entire program by personal relevance. "
                     + "Remove any keyword that is off, or add your own.", wide: wide)
                KeywordsCard(model: model)
                RelevanceScaleCard()
                note("This is all done locally. We do not save any data about you.")
            }
        }
    }

    private func head(_ title: String, _ text: String, wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 26, weight: .bold))
                .kerning(-0.52)
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.system(size: wide ? 17 : 15))
                .foregroundStyle(Theme.text2)
                .lineSpacing(wide ? 3.5 : 3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.init(top: 8, leading: 6, bottom: 4, trailing: 6))
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 15)).foregroundStyle(Theme.blue).padding(.vertical, 9).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Theme.faint)
            .lineSpacing(2.5)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.init(top: 2, leading: 6, bottom: 8, trailing: 6))
    }

    // MARK: The one button at the foot

    private var foot: some View {
        let label = model.obLabel
        return Button {
            if model.next() { close() }
        } label: {
            Text(label.text)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(label.skip ? Theme.text : .white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(label.skip ? Theme.field : Theme.text, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 760)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.92).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }
}

/// The site's back arrow (an open chevron, 12 x 20).
private struct BackChevron: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 10 / 12, y: r.minY + r.height * 2 / 20))
        p.addLine(to: CGPoint(x: r.minX + r.width * 2 / 12, y: r.minY + r.height * 10 / 20))
        p.addLine(to: CGPoint(x: r.minX + r.width * 10 / 12, y: r.minY + r.height * 18 / 20))
        return p
    }
}
