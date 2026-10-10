#!/usr/bin/env python3
"""Generate the checked-in Xcode project using only Python's standard library."""
import hashlib, json
from pathlib import Path
root = Path(__file__).resolve().parent.parent
objects = {}
def ident(name): return hashlib.sha1(name.encode()).hexdigest().upper()[:24]
def put(name, content):
    key = ident(name); objects[key] = content; return key
def q(value): return json.dumps(str(value))
def arr(values): return '(' + ', '.join(values) + ')'
product = put('product', 'isa = PBXFileReference; explicitFileType = wrapper.application; path = Mail.app; sourceTree = BUILT_PRODUCTS_DIR;')
files = []
builds = []
for path in sorted(list(root.glob('App/*.swift')) + list(root.glob('Features/**/*.swift')) + list(root.glob('Integrations/**/*.swift'))):
    rel = path.relative_to(root).as_posix()
    ref = put(rel, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q(rel)}; sourceTree = SOURCE_ROOT;')
    files.append(ref); builds.append(put('build:'+rel, f'isa = PBXBuildFile; fileRef = {ref};'))
resources = []
for locale in ['en', 'de']:
    ref = put('strings:'+locale, f'isa = PBXFileReference; lastKnownFileType = text.plist.strings; name = {locale}; path = Resources/{locale}.lproj/Localizable.strings; sourceTree = SOURCE_ROOT;')
    resources.append(ref)
strings = put('strings', f'isa = PBXVariantGroup; children = {arr(resources)}; name = Localizable.strings; sourceTree = "<group>";')
assets = put('assets', 'isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Resources/Assets.xcassets; sourceTree = SOURCE_ROOT;')
resbuild = [put('build:strings', f'isa = PBXBuildFile; fileRef = {strings};'),put('build:assets', f'isa = PBXBuildFile; fileRef = {assets};')]
files.extend([strings, assets])
package = put('package', 'isa = XCLocalSwiftPackageReference; relativePath = .;')
core = put('core', f'isa = XCSwiftPackageProductDependency; package = {package}; productName = MailCore;')
corebuild = put('corebuild', f'isa = PBXBuildFile; productRef = {core};')
sources = put('sources', f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = {arr(builds)}; runOnlyForDeploymentPostprocessing = 0;')
frameworks = put('frameworks', f'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ({corebuild}); runOnlyForDeploymentPostprocessing = 0;')
resourcephase = put('resources', f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = {arr(resbuild)}; runOnlyForDeploymentPostprocessing = 0;')
products = put('products', f'isa = PBXGroup; children = ({product}); name = Products; sourceTree = "<group>";')
group = put('group', f'isa = PBXGroup; children = {arr(files+[products])}; sourceTree = "<group>";')
configs = []
for mode in ['Debug', 'Release']:
    settings = {'SDKROOT':'macosx', 'MACOSX_DEPLOYMENT_TARGET':'26.0', 'SWIFT_VERSION':'6.0', 'SWIFT_STRICT_CONCURRENCY':'complete', 'PRODUCT_NAME':'Mail', 'PRODUCT_BUNDLE_IDENTIFIER':'local.mail.native', 'INFOPLIST_FILE':'Resources/Info.plist', 'CODE_SIGN_STYLE':'Manual', 'CODE_SIGN_IDENTITY':'-', 'DEVELOPMENT_TEAM':'', 'ENABLE_HARDENED_RUNTIME':'YES', 'ENABLE_APP_SANDBOX':'NO', 'CODE_SIGN_ENTITLEMENTS':'Resources/Mail.entitlements', 'ARCHS':'arm64', 'COMBINE_HIDPI_IMAGES':'YES', 'ASSETCATALOG_COMPILER_APPICON_NAME':'AppIcon', 'ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME':'AccentColor', 'SWIFT_EMIT_LOC_STRINGS':'YES', 'CLANG_ENABLE_MODULES':'YES', 'LD_RUNPATH_SEARCH_PATHS':'$(inherited) @executable_path/../Frameworks', 'SWIFT_OPTIMIZATION_LEVEL':'-Onone' if mode=='Debug' else '-O', 'DEBUG_INFORMATION_FORMAT':'dwarf' if mode=='Debug' else 'dwarf-with-dsym', 'ENABLE_TESTABILITY':'YES' if mode=='Debug' else 'NO'}
    configs.append(put('config:'+mode,'isa = XCBuildConfiguration; name = '+mode+'; buildSettings = {'+' '.join(k+' = '+q(v)+';' for k,v in settings.items())+'};'))
configlist = put('configs', f'isa = XCConfigurationList; buildConfigurations = {arr(configs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
target = put('target', f'isa = PBXNativeTarget; buildConfigurationList = {configlist}; buildPhases = {arr([sources, frameworks, resourcephase])}; buildRules = (); dependencies = (); name = Mail; packageProductDependencies = ({core}); productName = Mail; productReference = {product}; productType = "com.apple.product-type.application";')
project = put('project', f'isa = PBXProject; attributes = {{BuildIndependentTargetsInParallel = YES; LastUpgradeCheck = 2700;}}; buildConfigurationList = {configlist}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, de, Base); mainGroup = {group}; packageReferences = ({package}); productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = ({target});')
proj = root/'Mail.xcodeproj'; proj.mkdir(exist_ok=True)
(proj/'project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 60; objects = {\n'+ '\n'.join(key+' = {'+value+'};' for key,value in objects.items())+'\n}; rootObject = '+project+'; }\n')
schemes = proj/'xcshareddata/xcschemes'; schemes.mkdir(parents=True,exist_ok=True)
(schemes/'Mail.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.3"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="Mail.app" BlueprintName="Mail" ReferencedContainer="container:Mail.xcodeproj"/></BuildActionEntry></BuildActionEntries></BuildAction><TestAction buildConfiguration="Debug" shouldUseLaunchSchemeArgsEnv="YES"/><LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="Mail.app" BlueprintName="Mail" ReferencedContainer="container:Mail.xcodeproj"/></BuildableProductRunnable></LaunchAction><ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"/><AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/></Scheme>''')
print('Generated Mail.xcodeproj')
