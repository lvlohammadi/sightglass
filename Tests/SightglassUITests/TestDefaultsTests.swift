import Testing

/// The sweep deletes only files the tests make.
@Suite struct TestDefaultsTests {
    @Test func onlyTestDomainFilesMatch() {
        let uuid = "081E5DB7-36AD-4886-BA97-A90FBA33B8A7"
        #expect(TestDefaults.isTestDomainFile("sightglass.test.stored.\(uuid).plist"))
        #expect(TestDefaults.isTestDomainFile("sightglass.tests.\(uuid).plist"))
        #expect(TestDefaults.isTestDomainFile("search-\(uuid).plist"))
        #expect(!TestDefaults.isTestDomainFile("io.github.lvlohammadi.sightglass.plist"))
        #expect(!TestDefaults.isTestDomainFile("sightglass.test.phrasing.empty.plist"))
        #expect(!TestDefaults.isTestDomainFile("search-\(uuid).plist.backup"))
        #expect(!TestDefaults.isTestDomainFile("com.example.search-\(uuid).plist"))
        #expect(!TestDefaults.isTestDomainFile("searches-\(uuid).plist"))
    }
}
