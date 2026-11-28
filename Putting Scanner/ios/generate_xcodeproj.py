#!/usr/bin/env python3
"""Generate PuttingScanner.xcodeproj (no external dependencies). Run from anywhere."""
from __future__ import annotations
from pathlib import Path
import hashlib

ROOT = Path(__file__).resolve().parent
APP = ROOT / "PuttingScanner"
TESTS = ROOT / "PuttingScannerTests"
OUT = ROOT / "PuttingScanner.xcodeproj" / "project.pbxproj"
SCHEME = ROOT / "PuttingScanner.xcodeproj" / "xcshareddata" / "xcschemes" / "PuttingScanner.xcscheme"


def oid(label: str) -> str:
    return hashlib.sha1(("PuttingScanner:" + label).encode()).hexdigest().upper()[:24]


def q(value: str) -> str:
    return f'"{value}"' if any(c in value for c in ' .-/"$()+') else value


app_sources = sorted(p.name for p in APP.glob("*.swift"))
test_sources = sorted(p.name for p in TESTS.glob("*.swift"))
objects: list[str] = []


def add(identifier: str, body: str) -> None:
    objects.append(f"\t\t{identifier} = {{\n{body}\n\t\t}};")


for name in app_sources:
    add(oid("file:app:" + name), f"\t\t\tisa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q(name)}; sourceTree = \"<group>\";")
    add(oid("build:app:" + name), f"\t\t\tisa = PBXBuildFile; fileRef = {oid('file:app:' + name)} /* {name} */;")
for name in test_sources:
    add(oid("file:test:" + name), f"\t\t\tisa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q(name)}; sourceTree = \"<group>\";")
    add(oid("build:test:" + name), f"\t\t\tisa = PBXBuildFile; fileRef = {oid('file:test:' + name)} /* {name} */;")

add(oid("file:assets"), "\t\t\tisa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = \"<group>\";")
add(oid("build:assets"), f"\t\t\tisa = PBXBuildFile; fileRef = {oid('file:assets')} /* Assets.xcassets */;")
add(oid("file:plist"), "\t\t\tisa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = \"<group>\";")
add(oid("product:app"), "\t\t\texplicitFileType = wrapper.application; includeInIndex = 0; isa = PBXFileReference; path = PuttingScanner.app; sourceTree = BUILT_PRODUCTS_DIR;")
add(oid("product:tests"), "\t\t\texplicitFileType = wrapper.cfbundle; includeInIndex = 0; isa = PBXFileReference; path = PuttingScannerTests.xctest; sourceTree = BUILT_PRODUCTS_DIR;")

app_children = [f"{oid('file:app:' + n)} /* {n} */" for n in app_sources] + [f"{oid('file:assets')} /* Assets.xcassets */", f"{oid('file:plist')} /* Info.plist */"]
test_children = [f"{oid('file:test:' + n)} /* {n} */" for n in test_sources]
add(oid("group:app"), "\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t" + ",\n\t\t\t\t".join(app_children) + ",\n\t\t\t);\n\t\t\tpath = PuttingScanner; sourceTree = \"<group>\";")
add(oid("group:tests"), "\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t" + ",\n\t\t\t\t".join(test_children) + ",\n\t\t\t);\n\t\t\tpath = PuttingScannerTests; sourceTree = \"<group>\";")
add(oid("group:products"), f"\t\t\tisa = PBXGroup; children = ( {oid('product:app')} /* PuttingScanner.app */, {oid('product:tests')} /* PuttingScannerTests.xctest */, ); name = Products; sourceTree = \"<group>\";")
add(oid("group:root"), f"\t\t\tisa = PBXGroup; children = ( {oid('group:app')} /* PuttingScanner */, {oid('group:tests')} /* PuttingScannerTests */, {oid('group:products')} /* Products */, ); sourceTree = \"<group>\";")

app_builds = ",\n\t\t\t\t".join(f"{oid('build:app:' + n)} /* {n} in Sources */" for n in app_sources)
test_builds = ",\n\t\t\t\t".join(f"{oid('build:test:' + n)} /* {n} in Sources */" for n in test_sources)
add(oid("phase:app:sources"), "\t\t\tisa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (\n\t\t\t\t" + app_builds + ",\n\t\t\t); runOnlyForDeploymentPostprocessing = 0;")
add(oid("phase:test:sources"), "\t\t\tisa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (\n\t\t\t\t" + test_builds + ",\n\t\t\t); runOnlyForDeploymentPostprocessing = 0;")
for label in ("app:frameworks", "test:frameworks"):
    add(oid("phase:" + label), "\t\t\tisa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;")
add(oid("phase:app:resources"), f"\t\t\tisa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ( {oid('build:assets')} /* Assets.xcassets in Resources */, ); runOnlyForDeploymentPostprocessing = 0;")
add(oid("phase:test:resources"), "\t\t\tisa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;")

add(oid("proxy:test-app"), f"\t\t\tisa = PBXContainerItemProxy; containerPortal = {oid('project')} /* Project object */; proxyType = 1; remoteGlobalIDString = {oid('target:app')}; remoteInfo = PuttingScanner;")
add(oid("dependency:test-app"), f"\t\t\tisa = PBXTargetDependency; target = {oid('target:app')} /* PuttingScanner */; targetProxy = {oid('proxy:test-app')} /* PBXContainerItemProxy */;")

add(oid("target:app"), f"\t\t\tisa = PBXNativeTarget; buildConfigurationList = {oid('configlist:app')} /* Build configuration list for PBXNativeTarget \"PuttingScanner\" */; buildPhases = ( {oid('phase:app:sources')} /* Sources */, {oid('phase:app:frameworks')} /* Frameworks */, {oid('phase:app:resources')} /* Resources */, ); buildRules = (); dependencies = (); name = PuttingScanner; productName = PuttingScanner; productReference = {oid('product:app')} /* PuttingScanner.app */; productType = \"com.apple.product-type.application\";")
add(oid("target:tests"), f"\t\t\tisa = PBXNativeTarget; buildConfigurationList = {oid('configlist:tests')} /* Build configuration list for PBXNativeTarget \"PuttingScannerTests\" */; buildPhases = ( {oid('phase:test:sources')} /* Sources */, {oid('phase:test:frameworks')} /* Frameworks */, {oid('phase:test:resources')} /* Resources */, ); buildRules = (); dependencies = ( {oid('dependency:test-app')} /* PBXTargetDependency */, ); name = PuttingScannerTests; productName = PuttingScannerTests; productReference = {oid('product:tests')} /* PuttingScannerTests.xctest */; productType = \"com.apple.product-type.bundle.unit-test\";")

add(oid("project"), f"\t\t\tisa = PBXProject; attributes = {{ BuildIndependentTargetsInParallel = 1; LastSwiftUpdateCheck = 1600; LastUpgradeCheck = 1600; TargetAttributes = {{ {oid('target:app')} = {{ CreatedOnToolsVersion = 16.0; }}; {oid('target:tests')} = {{ CreatedOnToolsVersion = 16.0; TestTargetID = {oid('target:app')}; }}; }}; }}; buildConfigurationList = {oid('configlist:project')} /* Build configuration list for PBXProject \"PuttingScanner\" */; compatibilityVersion = \"Xcode 14.0\"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = ( en, Base, ); mainGroup = {oid('group:root')}; productRefGroup = {oid('group:products')} /* Products */; projectDirPath = \"\"; projectRoot = \"\"; targets = ( {oid('target:app')} /* PuttingScanner */, {oid('target:tests')} /* PuttingScannerTests */, );")


def config(label: str, settings: dict[str, str]) -> str:
    body = "\n".join(f"\t\t\t\t{k} = {v};" for k, v in settings.items())
    add(oid("config:" + label), f"\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{body}\n\t\t\t}};\n\t\t\tname = {label.split(':')[-1]};")
    return oid("config:" + label)


project_common = {
    "CLANG_ENABLE_MODULES": "YES", "CLANG_ENABLE_OBJC_ARC": "YES", "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "GCC_C_LANGUAGE_STANDARD": "gnu17", "SWIFT_VERSION": "5.0", "SWIFT_STRICT_CONCURRENCY": "minimal",
}
project_debug = project_common | {"DEBUG_INFORMATION_FORMAT": "dwarf", "ENABLE_TESTABILITY": "YES", "GCC_OPTIMIZATION_LEVEL": "0", "SWIFT_OPTIMIZATION_LEVEL": '"-Onone"'}
project_release = project_common | {"DEBUG_INFORMATION_FORMAT": '"dwarf-with-dsym"', "SWIFT_COMPILATION_MODE": "wholemodule", "SWIFT_OPTIMIZATION_LEVEL": '"-O"'}
app_common = {
    "ASSETCATALOG_COMPILER_ACCENT_COLOR_NAME": "AccentColor", "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "CODE_SIGN_STYLE": "Automatic", "CURRENT_PROJECT_VERSION": "1", "GENERATE_INFOPLIST_FILE": "NO",
    "INFOPLIST_FILE": '"PuttingScanner/Info.plist"', "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
    "MARKETING_VERSION": "0.1", "PRODUCT_BUNDLE_IDENTIFIER": "com.example.PuttingScanner",
    "PRODUCT_NAME": '"$(TARGET_NAME)"', "SDKROOT": "iphoneos", "SUPPORTED_PLATFORMS": '"iphoneos iphonesimulator"',
    "SUPPORTS_MACCATALYST": "NO", "SWIFT_EMIT_LOC_STRINGS": "YES", "TARGETED_DEVICE_FAMILY": '"1,2"',
}
test_common = {
    "BUNDLE_LOADER": '"$(TEST_HOST)"', "CODE_SIGN_STYLE": "Automatic", "GENERATE_INFOPLIST_FILE": "YES",
    "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "PRODUCT_BUNDLE_IDENTIFIER": "com.example.PuttingScannerTests",
    "PRODUCT_NAME": '"$(TARGET_NAME)"', "SDKROOT": "iphoneos", "SWIFT_VERSION": "5.0",
    "TARGETED_DEVICE_FAMILY": '"1,2"', "TEST_HOST": '"$(BUILT_PRODUCTS_DIR)/PuttingScanner.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/PuttingScanner"',
}
config("project:Debug", project_debug)
config("project:Release", project_release)
config("app:Debug", app_common | {"SWIFT_ACTIVE_COMPILATION_CONDITIONS": '"DEBUG $(inherited)"'})
config("app:Release", app_common)
config("tests:Debug", test_common | {"SWIFT_ACTIVE_COMPILATION_CONDITIONS": '"DEBUG $(inherited)"'})
config("tests:Release", test_common)

for name in ("project", "app", "tests"):
    add(oid("configlist:" + name), f"\t\t\tisa = XCConfigurationList; buildConfigurations = ( {oid(f'config:{name}:Debug')} /* Debug */, {oid(f'config:{name}:Release')} /* Release */, ); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;")

text = "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 56;\n\tobjects = {\n"
text += "\n".join(objects)
text += f"\n\t}};\n\trootObject = {oid('project')} /* Project object */;\n}}\n"
OUT.parent.mkdir(parents=True, exist_ok=True)
OUT.write_text(text)

app_id, test_id = oid("target:app"), oid("target:tests")
ref = lambda blueprint, name: f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{blueprint}" BuildableName="{name}" BlueprintName="{name.split(".")[0]}" ReferencedContainer="container:PuttingScanner.xcodeproj"/>'
SCHEME.parent.mkdir(parents=True, exist_ok=True)
SCHEME.write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
    <BuildActionEntries>
      <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
        {ref(app_id, "PuttingScanner.app")}
      </BuildActionEntry>
    </BuildActionEntries>
  </BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
    <Testables><TestableReference skipped="NO">{ref(test_id, "PuttingScannerTests.xctest")}</TestableReference></Testables>
  </TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="NO">
    <BuildableProductRunnable runnableDebuggingMode="0">{ref(app_id, "PuttingScanner.app")}</BuildableProductRunnable>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref(app_id, "PuttingScanner.app")}</BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
print(f"generated {OUT} with {len(app_sources)} app sources and {len(test_sources)} test sources")
