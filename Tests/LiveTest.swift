import Foundation

@main enum Sample {
    static func main() {
        let client = CodexTranslator()
        client.start("先讨论如何缩短预览文件的时间，不要改代码。") { result in
            do {
                let t = try result.get()
                print(t.prompt, t.referenceIDs)
                exit(t.body.isEmpty ? 1 : 0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        dispatchMain()
    }
}
