import SwiftUI

struct AboutView: View {
    var versionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "版本 \(v) (Build \(b))"
    }

    var body: some View {
        VStack(spacing: 20) {
            // 应用图标（如果你有的话）
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 80, height: 80)

            VStack(spacing: 5) {
                Text("TripHUD")
                    .font(.title)
                    .bold()
                Text(versionText)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            
            Divider()
            
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("关于作者")
                        .font(.headline)
                    Text("我是一名零代码经验的开发者，在 Claude 等 AI 工具的协助下，完成了这款为智驾测试和行车数据可视化而生的 App。")
                    
                    Text("技术致敬")
                        .font(.headline)
                        .padding(.top, 5)
                    Text("特别感谢 @Rocky 开发的 Puked App 提供的底层数据支持。")
                    
                    Text("核心特征")
                        .font(.headline)
                        .padding(.top, 5)
                    Text("• 五大硬核 HUD 组件自定义\n• 静态零偏校准与重力剥离\n• 30fps Catmull-Rom 数据插值") // [cite: 10, 27, 44]
                }
                .font(.body)
            }
            .frame(height: 200)
            
            Text("© 2026 Nerotam. All rights reserved.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(30)
        .frame(width: 450) // macOS 标准关于窗口宽度
    }
}
