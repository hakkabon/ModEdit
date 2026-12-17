import ModEditCore
import IncrementalParsing
import DOTRendering
import SwiftLayoutRendering
import SwiftUI

struct PadGraph: View {
    let drawing: DOTDrawing
    let reveal: (SourceRange) -> Void

    var body: some View {
        GeometryReader { viewport in
            let width = max(viewport.size.width, drawing.scene.bounds.width + 48)
            let height = max(viewport.size.height, drawing.scene.bounds.height + 48)
            let offset = CGPoint(x: width / 2 - drawing.scene.bounds.midX, y: height / 2 - drawing.scene.bounds.midY)
            ScrollView([.horizontal, .vertical]) {
                GraphDrawingView(drawing.scene, offset: offset) { node in
                    if let source = drawing.sources[node.id] {
                        Button { reveal(source.range) } label: {
                            Text(node.label).font(.system(size: 13))
                                .lineLimit(3)
                                .frame(width: node.size.width, height: node.size.height)
                                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).stroke(.tint))
                        }.buttonStyle(.plain)
                    }
                }.frame(width: width, height: height)
            }
        }
    }

}
