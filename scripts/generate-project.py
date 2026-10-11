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
icon_ref = put('mail-icon', 'isa = PBXFileReference; lastKnownFileType = folder.icon; path = Resources/MailIcon.icon; sourceTree = SOURCE_ROOT;')
resbuild = [put('build:strings', f'isa = PBXBuildFile; fileRef = {strings};'),put('build:assets', f'isa = PBXBuildFile; fileRef = {assets};')]
resbuild.append(put('build:mail-icon', f'isa = PBXBuildFile; fileRef = {icon_ref};'))
files.extend([strings, assets, icon_ref])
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
    settings = {'SDKROOT':'macosx', 'MACOSX_DEPLOYMENT_TARGET':'26.0', 'SWIFT_VERSION':'6.0', 'SWIFT_STRICT_CONCURRENCY':'complete', 'PRODUCT_NAME':'Mail', 'PRODUCT_BUNDLE_IDENTIFIER':'local.mail.native', 'INFOPLIST_FILE':'Resources/Info.plist', 'CODE_SIGN_STYLE':'Manual', 'CODE_SIGN_IDENTITY':'-', 'DEVELOPMENT_TEAM':'', 'ENABLE_HARDENED_RUNTIME':'YES', 'ENABLE_APP_SANDBOX':'NO', 'CODE_SIGN_ENTITLEMENTS':'Resources/Mail.entitlements', 'ARCHS':'arm64', 'COMBINE_HIDPI_IMAGES':'YES', 'ASSETCATALOG_COMPILER_APPICON_NAME':'MailIcon', 'ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME':'AccentColor', 'SWIFT_EMIT_LOC_STRINGS':'YES', 'CLANG_ENABLE_MODULES':'YES', 'LD_RUNPATH_SEARCH_PATHS':'$(inherited) @executable_path/../Frameworks', 'SWIFT_OPTIMIZATION_LEVEL':'-Onone' if mode=='Debug' else '-O', 'DEBUG_INFORMATION_FORMAT':'dwarf' if mode=='Debug' else 'dwarf-with-dsym', 'ENABLE_TESTABILITY':'YES' if mode=='Debug' else 'NO'}
    configs.append(put('config:'+mode,'isa = XCBuildConfiguration; name = '+mode+'; buildSettings = {'+' '.join(q(k)+' = '+q(v)+';' for k,v in settings.items())+'};'))
configlist = put('configs', f'isa = XCConfigurationList; buildConfigurations = {arr(configs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
target = put('target', f'isa = PBXNativeTarget; buildConfigurationList = {configlist}; buildPhases = {arr([sources, frameworks, resourcephase])}; buildRules = (); dependencies = (); name = Mail; packageProductDependencies = ({core}); productName = Mail; productReference = {product}; productType = "com.apple.product-type.application";')
# Native iOS / iPadOS target shares repositories, models and the application store.
mobile_product = put('mobile:product', 'isa = PBXFileReference; explicitFileType = wrapper.application; path = Mail.app; sourceTree = BUILT_PRODUCTS_DIR;')
mobile_refs = []; mobile_builds = []
shared = ['Features/Composer/SignatureTemplates.swift', 'Features/Composer/SignatureCardView.swift', 'App/MailStore.swift', 'Features/AI/AIViewModel.swift', 'Features/Shared/SearchMarkedText.swift', 'Integrations/Contacts/ContactSuggestions.swift', 'Integrations/Notifications/NotificationService.swift', 'Integrations/QuickLook/AttachmentFiles.swift']
for rel in shared + [p.relative_to(root).as_posix() for p in sorted(root.glob('Mobile/*.swift'))]:
    ref = ident(rel) if rel in shared else put(rel, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q(rel)}; sourceTree = SOURCE_ROOT;')
    mobile_refs.append(ref); mobile_builds.append(put('mobile:build:'+rel, f'isa = PBXBuildFile; fileRef = {ref};'))
mobile_assets = put('mobile:assets', 'isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Mobile/Assets.xcassets; sourceTree = SOURCE_ROOT;')
mobile_sources = put('mobile:sources', f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = {arr(mobile_builds)}; runOnlyForDeploymentPostprocessing = 0;')
mobile_frameworks = put('mobile:frameworks', f'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ({corebuild}); runOnlyForDeploymentPostprocessing = 0;')
mobile_resources = put('mobile:resources', f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = {arr([resbuild[0], put("mobile:build:assets", f"isa = PBXBuildFile; fileRef = {mobile_assets};"), put("mobile:build:icon", f"isa = PBXBuildFile; fileRef = {icon_ref};")])}; runOnlyForDeploymentPostprocessing = 0;')
oauth_config = put('mobile:oauth-config', 'isa = PBXFileReference; lastKnownFileType = text.xcconfig; path = Mobile/GoogleOAuth.xcconfig; sourceTree = SOURCE_ROOT;')
mobile_configs = []
for mode in ['Debug', 'Release']:
    settings = {'SDKROOT':'iphoneos', 'SUPPORTED_PLATFORMS':'iphoneos iphonesimulator', 'IPHONEOS_DEPLOYMENT_TARGET':'26.0', 'TARGETED_DEVICE_FAMILY':'1,2', 'SWIFT_VERSION':'6.0', 'SWIFT_STRICT_CONCURRENCY':'complete', 'PRODUCT_NAME':'Mail', 'PRODUCT_MODULE_NAME':'MailMobile', 'PRODUCT_BUNDLE_IDENTIFIER':'dev.lucaaa.mail', 'INFOPLIST_FILE':'Mobile/Info.plist', 'CODE_SIGN_STYLE':'Automatic', 'DEVELOPMENT_TEAM':'', 'ASSETCATALOG_COMPILER_APPICON_NAME':'MailIcon', 'SWIFT_EMIT_LOC_STRINGS':'YES', 'CLANG_ENABLE_MODULES':'YES', 'LD_RUNPATH_SEARCH_PATHS':'$(inherited) @executable_path/Frameworks', 'SWIFT_OPTIMIZATION_LEVEL':'-Onone' if mode=='Debug' else '-O', 'DEBUG_INFORMATION_FORMAT':'dwarf' if mode=='Debug' else 'dwarf-with-dsym', 'ENABLE_TESTABILITY':'YES' if mode=='Debug' else 'NO', 'CODE_SIGN_IDENTITY[sdk=iphoneos*]':'Apple Development', 'CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]':'Mobile/Simulator.entitlements'}
    mobile_configs.append(put('mobile:config:'+mode, 'isa = XCBuildConfiguration; baseConfigurationReference = '+oauth_config+'; name = '+mode+'; buildSettings = {'+' '.join(q(k)+' = '+q(v)+';' for k,v in settings.items())+'};'))
mobile_configlist = put('mobile:configs', f'isa = XCConfigurationList; buildConfigurations = {arr(mobile_configs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
mobile_target = put('mobile:target', f'isa = PBXNativeTarget; buildConfigurationList = {mobile_configlist}; buildPhases = {arr([mobile_sources,mobile_frameworks,mobile_resources])}; buildRules = (); dependencies = (); name = MailMobile; packageProductDependencies = ({core}); productName = Mail; productReference = {mobile_product}; productType = "com.apple.product-type.application";')
mobile_group = put('mobile:group', f'isa = PBXGroup; children = {arr([r for r in mobile_refs if r not in files]+[mobile_assets, oauth_config])}; name = Mobile; sourceTree = "<group>";')
objects[group] = f'isa = PBXGroup; children = {arr(files+[mobile_group,products])}; sourceTree = "<group>";'
objects[products] = f'isa = PBXGroup; children = ({product},{mobile_product}); name = Products; sourceTree = "<group>";'
# Hosted iOS tests exercise the real UIKit editor and shared repositories.
test_product = put('mobile:test:product', 'isa = PBXFileReference; explicitFileType = wrapper.cfbundle; path = MailMobileTests.xctest; sourceTree = BUILT_PRODUCTS_DIR;')
test_refs=[]; test_builds=[]
for path in sorted(root.glob('MobileTests/*.swift')):
    rel=path.relative_to(root).as_posix()
    ref=put(rel, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q(rel)}; sourceTree = SOURCE_ROOT;')
    test_refs.append(ref); test_builds.append(put('test:build:'+rel, f'isa = PBXBuildFile; fileRef = {ref};'))
test_sources=put('mobile:test:sources', f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = {arr(test_builds)}; runOnlyForDeploymentPostprocessing = 0;')
test_frameworks=put('mobile:test:frameworks', f'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ({corebuild}); runOnlyForDeploymentPostprocessing = 0;')
test_configs=[]
for mode in ['Debug','Release']:
    settings={'SDKROOT':'iphoneos','SUPPORTED_PLATFORMS':'iphoneos iphonesimulator','IPHONEOS_DEPLOYMENT_TARGET':'26.0','TARGETED_DEVICE_FAMILY':'1,2','SWIFT_VERSION':'6.0','SWIFT_STRICT_CONCURRENCY':'complete','PRODUCT_NAME':'MailMobileTests','PRODUCT_BUNDLE_IDENTIFIER':'dev.lucaaa.mail.tests','GENERATE_INFOPLIST_FILE':'YES','CODE_SIGN_STYLE':'Automatic','TEST_HOST':'$(BUILT_PRODUCTS_DIR)/Mail.app/Mail','BUNDLE_LOADER':'$(TEST_HOST)','SWIFT_OPTIMIZATION_LEVEL':'-Onone','LD_RUNPATH_SEARCH_PATHS':'$(inherited) @executable_path/Frameworks @loader_path/Frameworks'}
    test_configs.append(put('mobile:test:config:'+mode, 'isa = XCBuildConfiguration; name = '+mode+'; buildSettings = {'+' '.join(q(k)+' = '+q(v)+';' for k,v in settings.items())+'};'))
test_configlist=put('mobile:test:configs', f'isa = XCConfigurationList; buildConfigurations = {arr(test_configs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Debug;')
proxy=put('mobile:test:proxy', f'isa = PBXContainerItemProxy; containerPortal = {ident("project")}; proxyType = 1; remoteGlobalIDString = {mobile_target}; remoteInfo = MailMobile;')
dependency=put('mobile:test:dependency', f'isa = PBXTargetDependency; target = {mobile_target}; targetProxy = {proxy};')
test_target=put('mobile:test:target', f'isa = PBXNativeTarget; buildConfigurationList = {test_configlist}; buildPhases = {arr([test_sources,test_frameworks])}; buildRules = (); dependencies = ({dependency}); name = MailMobileTests; packageProductDependencies = ({core}); productName = MailMobileTests; productReference = {test_product}; productType = "com.apple.product-type.bundle.unit-test";')
test_group=put('mobile:test:group', f'isa = PBXGroup; children = {arr(test_refs)}; name = MobileTests; sourceTree = "<group>";')
objects[group] = f'isa = PBXGroup; children = {arr(files+[mobile_group,test_group,products])}; sourceTree = "<group>";'
objects[products] = f'isa = PBXGroup; children = ({product},{mobile_product},{test_product}); name = Products; sourceTree = "<group>";'
project = put('project', f'isa = PBXProject; attributes = {{BuildIndependentTargetsInParallel = YES; LastUpgradeCheck = 2700;}}; buildConfigurationList = {configlist}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, de, Base); mainGroup = {group}; packageReferences = ({package}); productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = ({target}, {mobile_target}, {test_target});')
proj = root/'Mail.xcodeproj'; proj.mkdir(exist_ok=True)
(proj/'project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 60; objects = {\n'+ '\n'.join(key+' = {'+value+'};' for key,value in objects.items())+'\n}; rootObject = '+project+'; }\n')
schemes = proj/'xcshareddata/xcschemes'; schemes.mkdir(parents=True,exist_ok=True)
(schemes/'Mail.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.3"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="Mail.app" BlueprintName="Mail" ReferencedContainer="container:Mail.xcodeproj"/></BuildActionEntry></BuildActionEntries></BuildAction><TestAction buildConfiguration="Debug" shouldUseLaunchSchemeArgsEnv="YES"/><LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="Mail.app" BlueprintName="Mail" ReferencedContainer="container:Mail.xcodeproj"/></BuildableProductRunnable></LaunchAction><ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"/><AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/></Scheme>''')
mobile_scheme = (schemes/'Mail.xcscheme').read_text().replace(target,mobile_target).replace('BlueprintName="Mail"','BlueprintName="MailMobile"')
mobile_scheme = mobile_scheme.replace('<TestAction buildConfiguration="Debug" shouldUseLaunchSchemeArgsEnv="YES"/>', f'<TestAction buildConfiguration="Debug" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{test_target}" BuildableName="MailMobileTests.xctest" BlueprintName="MailMobileTests" ReferencedContainer="container:Mail.xcodeproj"/></TestableReference></Testables></TestAction>')
(schemes/'MailMobile.xcscheme').write_text(mobile_scheme)
print('Generated Mail.xcodeproj (macOS + iOS/iPadOS)')
