import Foundation
import FinderKit
import Testing
@testable import MacStewardApp

@Suite struct FinderAssistantTests {
    @Test func appleScriptStringsAreEscaped() {
        #expect(appleScriptString(#"a "b" \c"#) == #""a \"b\" \\c""#)
        #expect(appleScriptString("中文 路径") == "\"中文 路径\"")
    }


    @Test func fileSizesUseFinderUnits() {
        #expect(!FileSize.string(0).isEmpty, "0 字节在英文环境下是 Zero KB，只要求有内容")
        #expect(FileSize.string(1_500_000).contains("1.5"))
    }
}

@Suite struct TerminalServiceTests {
    @Test func serviceNamesMatchTheAppsInfoPlist() {
        // 名字必须和终端、iTerm2 的 NSServices 默认名完全一致，否则调用会静默失败
        #expect(FinderActionRunner.terminalService("terminal", tab: false) == "New Terminal at Folder")
        #expect(FinderActionRunner.terminalService("terminal", tab: true) == "New Terminal Tab at Folder")
        #expect(FinderActionRunner.terminalService("iterm", tab: false) == "New iTerm2 Window Here")
        #expect(FinderActionRunner.terminalService("iterm", tab: true) == "New iTerm2 Tab Here")
    }
}
