import SwiftUI

struct Workspace: View {
  @ObservedObject var s: Studio
  var body: some View {
    GeometryReader { geo in
      let insets = WorkspaceInsets(size: geo.size, tablet: false)
      let plan = WorkbenchPlan(insets, s)
      if s.preview {
        ReadingView(s: s)
      } else {
        VStack(spacing: insets.gap) {
          if !plan.focus { TopBar(s: s, plan: plan) }
          Workbench(s: s, plan: plan)
        }.padding(insets.padding).overCanvas(s)
      }
    }.frame(minWidth: 940, minHeight: 560).background { Desk() }.modifier(PhotoLookLayer(s: s))
      .sheet(isPresented: $s.showDPI) { DPIReportView(s: s) }
      .modifier(AppearanceRoot())
      .onChange(of: s.scale > 1 || s.photoLook != nil, initial: true) { _, zoomed in
        // The photograph can extend under the transparent window title bar.
        // Keep the project name on its own glass, out of the photograph.
        s.window?.titleVisibility = zoomed ? .hidden : .visible
      }
  }
}
