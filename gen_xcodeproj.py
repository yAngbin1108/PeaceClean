#!/usr/bin/env python3
"""Add PeaceCleanBall.dylib dynamic library target to PeaceClean.xcodeproj/project.pbxproj"""
import re, hashlib

P = '/var/minis/workspace/PeaceClean/PeaceClean.xcodeproj/project.pbxproj'
s = open(P).read()


def uid(*parts):
    return hashlib.md5(('pcball|' + '|'.join(parts)).encode()).hexdigest()[:24].upper()


T_TARGET = uid('target')
T_PRODUCT = uid('product')
T_SOURCES = uid('sources')
T_FRAMEWORKS = uid('frameworks')
T_CFG_D = uid('cfg', 'debug')
T_CFG_R = uid('cfg', 'release')
T_CFGLIST = uid('cfglist')
T_GRP = uid('group')
T_SRCREF = uid('srcref', 'PeaceCleanBall.m')
T_SRCBUILD = uid('srcbuild', 'PeaceCleanBall.m')
T_EMBEDBUILD = uid('embedbuild', 'PeaceCleanBall.dylib')
T_PROXY = uid('proxy')
T_DEP = uid('dep')
A_TARGET = 'CC1C8B382F71DF9C00206982'   # PeaceClean app target
A_PROJECT = 'CC1C8B312F71DF9C00206982'  # project object
A_PRODUCTS = 'CC1C8B3A2F71DF9C00206982'  # Products group
A_FRAMEWORKS_PHASE = '9F4A1D313C4E567890123456'  # Embed Frameworks phase

if T_TARGET in s:
    print('already added'); raise SystemExit

# 1) PBXBuildFile: source + embed
bf = f"""\t\t{T_SRCBUILD} /* PeaceCleanBall.m in Sources */ = {{isa = PBXBuildFile; fileRef = {T_SRCREF} /* PeaceCleanBall.m */; }};
\t\t{T_EMBEDBUILD} /* PeaceCleanBall.dylib in Embed Frameworks */ = {{isa = PBXBuildFile; fileRef = {T_PRODUCT} /* PeaceCleanBall.dylib */; settings = {{ATTRIBUTES = (CodeSignOnCopy, RemoveHeadersOnCopy, ); }}; }};
"""
s = s.replace('/* End PBXBuildFile section */', bf + '/* End PBXBuildFile section */', 1)

# 2) PBXFileReference for source, header, product
refs = f"""\t\t{T_SRCREF} /* PeaceCleanBall.m */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.c.objc; path = PeaceCleanBall/PeaceCleanBall.m; sourceTree = "<group>"; }};
\t\t{T_PRODUCT} /* PeaceCleanBall.dylib */ = {{isa = PBXFileReference; explicitFileType = "compiled.mach-o.dylib"; includeInIndex = 0; path = PeaceCleanBall.dylib; sourceTree = BUILT_PRODUCTS_DIR; }};
"""
s = s.replace('/* End PBXFileReference section */', refs + '/* End PBXFileReference section */', 1)

# 3) Embed Frameworks phase: add the build file
s = s.replace('''				9F4A1D423C4E567890123456 /* PeaceClean/lib/libgrabkernel2.dylib in Embed Frameworks */,
			);''', '''				9F4A1D423C4E567890123456 /* PeaceClean/lib/libgrabkernel2.dylib in Embed Frameworks */,
				''' + T_EMBEDBUILD + ''' /* PeaceCleanBall.dylib in Embed Frameworks */,
			);''', 1)

# 4) PBXGroup: add a PeaceCleanBall group + child in root group
grp = f"""\t\t{T_GRP} /* PeaceCleanBall */ = {{
			isa = PBXGroup;
			children = (
				{T_SRCREF} /* PeaceCleanBall.m */,
			);
			path = PeaceCleanBall;
			sourceTree = "<group>";
		}};
"""
s = s.replace('/* End PBXGroup section */', grp + '/* End PBXGroup section */', 1)

# add group to the root group's children (main group is "CC1C8B302F71DF9C00206982 = {" ... children ...)
m = re.search(r'(\t\tCC1C8B302F71DF9C00206982 = \{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = \(\n)', s)
assert m, 'root group not found'
s = s[:m.end()] + f"\t\t\t\t{T_GRP} /* PeaceCleanBall */,\n" + s[m.end():]

# add product to Products group children
m = re.search(r'(\t\tCC1C8B3A2F71DF9C00206982 /\* Products \*/ = \{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = \(\n)', s)
assert m, 'products group not found'
s = s[:m.end()] + f"\t\t\t\t{T_PRODUCT} /* PeaceCleanBall.dylib */,\n" + s[m.end():]

# 5) PBXSourcesBuildPhase for the new target
sps = f"""\t\t{T_SOURCES} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{T_SRCBUILD} /* PeaceCleanBall.m in Sources */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
"""
s = s.replace('/* End PBXSourcesBuildPhase section */', sps + '/* End PBXSourcesBuildPhase section */', 1)

# 6) PBXFrameworksBuildPhase for the new target
fws = f"""\t\t{T_FRAMEWORKS} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
"""
s = s.replace('/* End PBXFrameworksBuildPhase section */', fws + '/* End PBXFrameworksBuildPhase section */', 1)

# 7) PBXNativeTarget
nt = f"""\t\t{T_TARGET} /* PeaceCleanBall */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {T_CFGLIST} /* Build configuration list for PBXNativeTarget "PeaceCleanBall" */;
			buildPhases = (
				{T_SOURCES} /* Sources */,
				{T_FRAMEWORKS} /* Frameworks */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = PeaceCleanBall;
			productName = PeaceCleanBall;
			productReference = {T_PRODUCT} /* PeaceCleanBall.dylib */;
			productType = "com.apple.product-type.library.dynamic";
		}};
"""
s = s.replace('/* End PBXNativeTarget section */', nt + '/* End PBXNativeTarget section */', 1)

# 8) add target to project targets list
s = s.replace('''			targets = (
				CC1C8B382F71DF9C00206982 /* PeaceClean */,
			);''', '''			targets = (
				CC1C8B382F71DF9C00206982 /* PeaceClean */,
				''' + T_TARGET + ''' /* PeaceCleanBall */,
			);''', 1)

# 9) app target dependency on PeaceCleanBall target
proxy = f"""\t\t{T_PROXY} /* PBXContainerItemProxy */ = {{
			isa = PBXContainerItemProxy;
			containerPortal = {A_PROJECT} /* Project object */;
			proxyType = 1;
			remoteGlobalIDString = {T_TARGET};
			remoteInfo = PeaceCleanBall;
		}};
"""
s = s.replace('/* End PBXContainerItemProxy section */', proxy + '/* End PBXContainerItemProxy section */', 1)
dep = f"""\t\t{T_DEP} /* PBXTargetDependency */ = {{
			isa = PBXTargetDependency;
			target = {T_TARGET} /* PeaceCleanBall */;
			targetProxy = {T_PROXY} /* PBXContainerItemProxy */;
		}};
"""
s = s.replace('/* End PBXTargetDependency section */', dep + '/* End PBXTargetDependency section */', 1)
# attach to app target's dependencies list
m = re.search(r'(\t\tCC1C8B382F71DF9C00206982 /\* PeaceClean \*/ = \{\n.*?\n\t\t\tdependencies = \(\n)(\t\t\t\);)', s, re.S)
assert m, 'app target dependencies not found'
s = s[:m.end(1)] + f"\t\t\t\t{T_DEP} /* PBXTargetDependency */,\n" + s[m.end(1):]

# 10) build configurations
def cfg_block(cfg_id, name):
    return f"""\t\t{cfg_id} /* {name} */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				CODE_SIGN_STYLE = Automatic;
				EXECUTABLE_PREFIX = "";
				GENERATE_INFOPLIST_FILE = NO;
				HEADER_SEARCH_PATHS = (
					"$(inherited)",
					"$(SRCROOT)/PeaceCleanBall",
				);
				INFOPLIST_FILE = PeaceCleanBall/Info.plist;
				IPHONEOS_DEPLOYMENT_TARGET = 16.0;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				MARKETING_VERSION = 1.0;
				MACH_O_TYPE = mh_dylib;
				PRODUCT_BUNDLE_IDENTIFIER = com.peaceclean.ball;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SKIP_INSTALL = YES;
				SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = {name};
		}};
"""
s = s.replace('/* End XCBuildConfiguration section */',
              cfg_block(T_CFG_D, 'Debug') + cfg_block(T_CFG_R, 'Release') + '/* End XCBuildConfiguration section */', 1)

ccl = f"""\t\t{T_CFGLIST} /* Build configuration list for PBXNativeTarget "PeaceCleanBall" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{T_CFG_D} /* Debug */,
				{T_CFG_R} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
"""
s = s.replace('/* End XCConfigurationList section */', ccl + '/* End XCConfigurationList section */', 1)

open(P, 'w').write(s)
print('added PeaceCleanBall target; ids:', T_TARGET, T_PRODUCT)
