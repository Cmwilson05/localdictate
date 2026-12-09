#!/usr/bin/env python3
# Generates LocalDictate.xcodeproj/project.pbxproj in the shape of Portion's (objectVersion 56,
# fixed hex IDs with a type prefix). Scans the source folders so adding a file is a rerun.
import os, sys
ROOT = os.path.expanduser('~/Developer/LocalDictateiOS')

def swift_files(rel, recursive=False):
    base = os.path.join(ROOT, rel)
    out = []
    for dp, dn, fn in os.walk(base):
        dn.sort()
        for f in sorted(fn):
            if f.endswith('.swift'):
                out.append(os.path.relpath(os.path.join(dp, f), base))
        if not recursive: break
    return sorted(out)

core = swift_files('Core/Sources/DictateCore')
engine = swift_files('Core/Sources/DictateEngine')
app = swift_files('LocalDictate', recursive=True)
shared = swift_files('Shared')
widget = swift_files('LocalDictateActivity')

counter = {}
def nid(prefix):
    counter[prefix] = counter.get(prefix, 0) + 1
    return f"{prefix}{counter[prefix]:022X}"
# prefixes: A1 build files, A2 file refs, A3 build phases, A4 groups, A5 targets, A6 project,
# A7 configs, A8 config lists, A9 deps, AA proxy, AB package ref, AC product dep, AD copy-phase file
fileref = {}   # key -> id
def fr(key):
    if key not in fileref: fileref[key] = nid('A2')
    return fileref[key]

objs_bf, objs_fr = [], []
def add_fr(key, name, ftype, tree='"<group>"', extra=''):
    i = fr(key)
    objs_fr.append(f'\t\t{i} /* {name} */ = {{isa = PBXFileReference; {ftype}; {extra}path = {name}; sourceTree = {tree}; }};')
    return i

for f in core: add_fr('core/'+f, os.path.basename(f), 'lastKnownFileType = sourcecode.swift')
for f in engine: add_fr('engine/'+f, os.path.basename(f), 'lastKnownFileType = sourcecode.swift')
for f in app: add_fr('app/'+f, os.path.basename(f), 'lastKnownFileType = sourcecode.swift')
for f in shared: add_fr('shared/'+f, f, 'lastKnownFileType = sourcecode.swift')
for f in widget: add_fr('widget/'+f, f, 'lastKnownFileType = sourcecode.swift')
add_fr('app/Info.plist', 'Info.plist', 'lastKnownFileType = text.plist.xml')
add_fr('app/ent', 'LocalDictate.entitlements', 'lastKnownFileType = text.plist.entitlements')
add_fr('app/assets', 'Assets.xcassets', 'lastKnownFileType = folder.assetcatalog')
add_fr('widget/Info.plist', 'Info.plist', 'lastKnownFileType = text.plist.xml')
app_prod = add_fr('prod/app', 'LocalDictate.app', 'explicitFileType = wrapper.application', 'BUILT_PRODUCTS_DIR', 'includeInIndex = 0; ')
ext_prod = add_fr('prod/ext', 'LocalDictateActivity.appex', 'explicitFileType = "wrapper.app-extension"', 'BUILT_PRODUCTS_DIR', 'includeInIndex = 0; ')

def bf(phase_name, key, label, extra=''):
    i = nid('A1')
    objs_bf.append(f'\t\t{i} /* {label} in {phase_name} */ = {{isa = PBXBuildFile; fileRef = {fileref[key]} /* {label} */;{extra} }};')
    return i

app_src = [bf('Sources', 'core/'+f, os.path.basename(f)) for f in core]
app_src += [bf('Sources', 'engine/'+f, os.path.basename(f)) for f in engine]
app_src += [bf('Sources', 'app/'+f, os.path.basename(f)) for f in app]
app_src += [bf('Sources', 'shared/'+f, f) for f in shared]
ext_src = [bf('Sources', 'shared/'+f, f) for f in shared]
ext_src += [bf('Sources', 'widget/'+f, f) for f in widget]
app_res = [bf('Resources', 'app/assets', 'Assets.xcassets')]
embed = nid('A1')
objs_bf.append(f'\t\t{embed} /* LocalDictateActivity.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {ext_prod} /* LocalDictateActivity.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};')
pkg_ref = nid('AB'); pkg_dep = nid('AC')
fa_bf = nid('A1')
objs_bf.append(f'\t\t{fa_bf} /* FluidAudio in Frameworks */ = {{isa = PBXBuildFile; productRef = {pkg_dep} /* FluidAudio */; }};')

# groups
def group(name, children, path=None, gname=None):
    i = nid('A4')
    kids = '\n'.join(f'\t\t\t\t{c[0]} /* {c[1]} */,' for c in children)
    p = f'\t\t\tpath = {path};\n' if path else ''
    n = f'\t\t\tname = {gname};\n' if gname else ''
    s = f'\t\t{i} /* {name} */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n{kids}\n\t\t\t);\n{n}{p}\t\t\tsourceTree = "<group>";\n\t\t}};'
    return i, s

groups = []
def mk(name, children, path=None, gname=None):
    i, s = group(name, children, path, gname); groups.append(s); return (i, name)

# app subgroups by first path component
sub = {}
top = []
for f in app:
    parts = f.split('/')
    if len(parts) == 1: top.append(f)
    else: sub.setdefault(parts[0], []).append(f)
app_children = [(fileref['app/'+f], os.path.basename(f)) for f in top]
app_children += [(fileref['app/ent'], 'LocalDictate.entitlements'), (fileref['app/Info.plist'], 'Info.plist'), (fileref['app/assets'], 'Assets.xcassets')]
for d in sorted(sub):
    app_children.append(mk(d, [(fileref['app/'+f], os.path.basename(f)) for f in sub[d]], path=d))
g_app = mk('LocalDictate', app_children, path='LocalDictate')
g_shared = mk('Shared', [(fileref['shared/'+f], f) for f in shared], path='Shared')
g_core = mk('Core', [(fileref['core/'+f], os.path.basename(f)) for f in core], path='Core/Sources/DictateCore', gname='Core')
g_engine = mk('Engine', [(fileref['engine/'+f], os.path.basename(f)) for f in engine], path='Core/Sources/DictateEngine', gname='Engine')
g_widget = mk('LocalDictateActivity', [(fileref['widget/'+f], f) for f in widget] + [(fileref['widget/Info.plist'], 'Info.plist')], path='LocalDictateActivity')
g_prod = mk('Products', [(app_prod, 'LocalDictate.app'), (ext_prod, 'LocalDictateActivity.appex')], gname='Products')
g_root = mk('', [g_app, g_shared, g_core, g_engine, g_widget, g_prod])
# the root group is written without a name comment
groups[-1] = groups[-1].replace(f'{g_root[0]} /*  */', g_root[0])

ph_src_app, ph_fw_app, ph_res_app, ph_embed = nid('A3'), nid('A3'), nid('A3'), nid('A3')
ph_src_ext, ph_fw_ext, ph_res_ext = nid('A3'), nid('A3'), nid('A3')
t_app, t_ext, proj = nid('A5'), nid('A5'), nid('A6')
cfg = {k: nid('A7') for k in ['pd', 'pr', 'ad', 'ar', 'ed', 'er']}
cl = {k: nid('A8') for k in ['p', 'a', 'e']}
dep, proxy = nid('A9'), nid('AA')

def lst(items, label=None):
    return '\n'.join(f'\t\t\t\t{i[0]} /* {i[1]} */,' for i in items)

def files_of(ids, names):
    return '\n'.join(f'\t\t\t\t{i} /* {n} */,' for i, n in zip(ids, names))

app_src_names = [os.path.basename(f) + ' in Sources' for f in core] + [os.path.basename(f) + ' in Sources' for f in engine] + [os.path.basename(f) + ' in Sources' for f in app] + [f + ' in Sources' for f in shared]
ext_src_names = [f + ' in Sources' for f in shared] + [f + ' in Sources' for f in widget]

common = '''CLANG_ENABLE_MODULES = YES;
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = 1;
				DEVELOPMENT_TEAM = 25M98A7K39;
				GENERATE_INFOPLIST_FILE = YES;
				MARKETING_VERSION = 1.0;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SUPPORTS_MACCATALYST = NO;
				SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO;
				SWIFT_EMIT_LOC_STRINGS = YES;
				SWIFT_VERSION = 5.0;
				TARGETED_DEVICE_FAMILY = 1;'''
def appcfg(debug):
    return f'''{{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
				{common}
				CODE_SIGN_ENTITLEMENTS = LocalDictate/LocalDictate.entitlements;
				INFOPLIST_FILE = LocalDictate/Info.plist;
				INFOPLIST_KEY_CFBundleDisplayName = LocalDictate;
				INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES;
				INFOPLIST_KEY_UILaunchScreen_Generation = YES;
				INFOPLIST_KEY_UISupportedInterfaceOrientations = UIInterfaceOrientationPortrait;
				IPHONEOS_DEPLOYMENT_TARGET = 26.0;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = com.cmwilson.localdictate.ios;
			}};
			name = {"Debug" if debug else "Release"};
		}};'''
def extcfg(debug):
    cond = 'DEBUG WIDGET_EXTENSION' if debug else 'WIDGET_EXTENSION'
    return f'''{{
			isa = XCBuildConfiguration;
			buildSettings = {{
				APPLICATION_EXTENSION_API_ONLY = YES;
				{common}
				INFOPLIST_FILE = LocalDictateActivity/Info.plist;
				INFOPLIST_KEY_CFBundleDisplayName = LocalDictate;
				IPHONEOS_DEPLOYMENT_TARGET = 26.0;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
					"@executable_path/../../Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = com.cmwilson.localdictate.ios.activity;
				SKIP_INSTALL = YES;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = "{cond}";
			}};
			name = {"Debug" if debug else "Release"};
		}};'''

out = f'''// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 56;
	objects = {{

/* Begin PBXBuildFile section */
{chr(10).join(objs_bf)}
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
		{proxy} /* PBXContainerItemProxy */ = {{
			isa = PBXContainerItemProxy;
			containerPortal = {proj} /* Project object */;
			proxyType = 1;
			remoteGlobalIDString = {t_ext};
			remoteInfo = LocalDictateActivity;
		}};
/* End PBXContainerItemProxy section */

/* Begin PBXCopyFilesBuildPhase section */
		{ph_embed} /* Embed Foundation Extensions */ = {{
			isa = PBXCopyFilesBuildPhase;
			buildActionMask = 2147483647;
			dstPath = "";
			dstSubfolderSpec = 13;
			files = (
				{embed} /* LocalDictateActivity.appex in Embed Foundation Extensions */,
			);
			name = "Embed Foundation Extensions";
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXCopyFilesBuildPhase section */

/* Begin PBXFileReference section */
{chr(10).join(objs_fr)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		{ph_fw_app} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{fa_bf} /* FluidAudio in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{ph_fw_ext} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
{chr(10).join(groups)}
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{t_app} /* LocalDictate */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {cl['a']} /* Build configuration list for PBXNativeTarget "LocalDictate" */;
			buildPhases = (
				{ph_src_app} /* Sources */,
				{ph_fw_app} /* Frameworks */,
				{ph_res_app} /* Resources */,
				{ph_embed} /* Embed Foundation Extensions */,
			);
			buildRules = (
			);
			dependencies = (
				{dep} /* PBXTargetDependency */,
			);
			name = LocalDictate;
			packageProductDependencies = (
				{pkg_dep} /* FluidAudio */,
			);
			productName = LocalDictate;
			productReference = {app_prod} /* LocalDictate.app */;
			productType = "com.apple.product-type.application";
		}};
		{t_ext} /* LocalDictateActivity */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {cl['e']} /* Build configuration list for PBXNativeTarget "LocalDictateActivity" */;
			buildPhases = (
				{ph_src_ext} /* Sources */,
				{ph_fw_ext} /* Frameworks */,
				{ph_res_ext} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = LocalDictateActivity;
			productName = LocalDictateActivity;
			productReference = {ext_prod} /* LocalDictateActivity.appex */;
			productType = "com.apple.product-type.app-extension";
		}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{proj} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1500;
				LastUpgradeCheck = 1500;
				TargetAttributes = {{
					{t_app} = {{
						CreatedOnToolsVersion = 15.0;
					}};
					{t_ext} = {{
						CreatedOnToolsVersion = 15.0;
					}};
				}};
			}};
			buildConfigurationList = {cl['p']} /* Build configuration list for PBXProject "LocalDictate" */;
			compatibilityVersion = "Xcode 14.0";
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				Base,
			);
			mainGroup = {g_root[0]};
			packageReferences = (
				{pkg_ref} /* XCRemoteSwiftPackageReference "FluidAudio" */,
			);
			productRefGroup = {g_prod[0]} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{t_app} /* LocalDictate */,
				{t_ext} /* LocalDictateActivity */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		{ph_res_app} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{app_res[0]} /* Assets.xcassets in Resources */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{ph_res_ext} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{ph_src_app} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{files_of(app_src, app_src_names)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{ph_src_ext} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{files_of(ext_src, ext_src_names)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
		{dep} /* PBXTargetDependency */ = {{
			isa = PBXTargetDependency;
			target = {t_ext} /* LocalDictateActivity */;
			targetProxy = {proxy} /* PBXContainerItemProxy */;
		}};
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
		{cfg['pd']} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = dwarf;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				ENABLE_TESTABILITY = YES;
				ENABLE_USER_SCRIPT_SANDBOXING = YES;
				GCC_OPTIMIZATION_LEVEL = 0;
				IPHONEOS_DEPLOYMENT_TARGET = 26.0;
				ONLY_ACTIVE_ARCH = YES;
				SDKROOT = iphoneos;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
			}};
			name = Debug;
		}};
		{cfg['pr']} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
				ENABLE_NS_ASSERTIONS = NO;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				ENABLE_USER_SCRIPT_SANDBOXING = YES;
				IPHONEOS_DEPLOYMENT_TARGET = 26.0;
				SDKROOT = iphoneos;
				SWIFT_COMPILATION_MODE = wholemodule;
				VALIDATE_PRODUCT = YES;
			}};
			name = Release;
		}};
		{cfg['ad']} /* Debug */ = {appcfg(True)}
		{cfg['ar']} /* Release */ = {appcfg(False)}
		{cfg['ed']} /* Debug */ = {extcfg(True)}
		{cfg['er']} /* Release */ = {extcfg(False)}
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		{cl['p']} /* Build configuration list for PBXProject "LocalDictate" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{cfg['pd']} /* Debug */,
				{cfg['pr']} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{cl['a']} /* Build configuration list for PBXNativeTarget "LocalDictate" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{cfg['ad']} /* Debug */,
				{cfg['ar']} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{cl['e']} /* Build configuration list for PBXNativeTarget "LocalDictateActivity" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{cfg['ed']} /* Debug */,
				{cfg['er']} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
/* End XCConfigurationList section */

/* Begin XCRemoteSwiftPackageReference section */
		{pkg_ref} /* XCRemoteSwiftPackageReference "FluidAudio" */ = {{
			isa = XCRemoteSwiftPackageReference;
			repositoryURL = "https://github.com/FluidInference/FluidAudio";
			requirement = {{
				kind = exactVersion;
				version = 0.18.6;
			}};
		}};
/* End XCRemoteSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
		{pkg_dep} /* FluidAudio */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {pkg_ref} /* XCRemoteSwiftPackageReference "FluidAudio" */;
			productName = FluidAudio;
		}};
/* End XCSwiftPackageProductDependency section */
	}};
	rootObject = {proj} /* Project object */;
}}
'''
os.makedirs(os.path.join(ROOT, 'LocalDictate.xcodeproj'), exist_ok=True)
open(os.path.join(ROOT, 'LocalDictate.xcodeproj/project.pbxproj'), 'w').write(out)
print('wrote pbxproj:', len(core), 'core,', len(engine), 'engine,', len(app), 'app,', len(shared), 'shared,', len(widget), 'widget swift files')
