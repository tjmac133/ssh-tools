#!/usr/bin/env python3
"""生成 SSHTools.xcodeproj。云端没有 Xcode，因此用固定 ID 写出可打开的工程文件。"""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE_ROOT = ROOT / "SSHTools"
PROJECT_DIR = ROOT / "SSHTools.xcodeproj"


def uid(n: int) -> str:
    return f"A1B2C3D4E5F60718293A{n:04X}"


swift_files = sorted(SOURCE_ROOT.rglob("*.swift"))
if not swift_files:
    raise SystemExit("没有找到 Swift 源文件")

file_refs = []
build_files = []
source_entries = []
for index, path in enumerate(swift_files, start=1):
    relative = path.relative_to(ROOT).as_posix()
    file_id = uid(0x100 + index)
    build_id = uid(0x200 + index)
    file_refs.append(
        f'\t\t{file_id} /* {path.name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {relative}; sourceTree = SOURCE_ROOT; }};'
    )
    build_files.append(
        f"\t\t{build_id} /* {path.name} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_id} /* {path.name} */; }};"
    )
    source_entries.append(f"\t\t\t\t{build_id} /* {path.name} in Sources */,")

assets_ref = uid(0x10)
assets_build = uid(0x11)
info_ref = uid(0x12)
entitlements_ref = uid(0x13)
product_ref = uid(0x14)
group_root = uid(0x15)
group_sources = uid(0x16)
group_products = uid(0x17)
target_id = uid(0x18)
project_id = uid(0x19)
sources_phase = uid(0x1A)
resources_phase = uid(0x1B)
frameworks_phase = uid(0x1C)
project_config_list = uid(0x1D)
target_config_list = uid(0x1E)
project_debug = uid(0x1F)
project_release = uid(0x20)
target_debug = uid(0x21)
target_release = uid(0x22)
citadel_pkg = uid(0x23)
swiftterm_pkg = uid(0x24)
citadel_product = uid(0x25)
swiftterm_product = uid(0x26)
citadel_build = uid(0x27)
swiftterm_build = uid(0x28)
nio_pkg = uid(0x29)
niossh_pkg = uid(0x2A)
niocore_product = uid(0x2B)
niossh_product = uid(0x2C)
niocore_build = uid(0x2D)
niossh_build = uid(0x2E)

source_children = "\n".join(
    f"\t\t\t\t{uid(0x100 + index)} /* {path.name} */,"
    for index, path in enumerate(swift_files, start=1)
)

pbxproj = f"""// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 56;
	objects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_files)}
		{assets_build} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {assets_ref} /* Assets.xcassets */; }};
		{citadel_build} /* Citadel in Frameworks */ = {{isa = PBXBuildFile; productRef = {citadel_product} /* Citadel */; }};
		{swiftterm_build} /* SwiftTerm in Frameworks */ = {{isa = PBXBuildFile; productRef = {swiftterm_product} /* SwiftTerm */; }};
		{niocore_build} /* NIOCore in Frameworks */ = {{isa = PBXBuildFile; productRef = {niocore_product} /* NIOCore */; }};
		{niossh_build} /* NIOSSH in Frameworks */ = {{isa = PBXBuildFile; productRef = {niossh_product} /* NIOSSH */; }};
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
{chr(10).join(file_refs)}
		{assets_ref} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = SSHTools/Assets.xcassets; sourceTree = SOURCE_ROOT; }};
		{info_ref} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = SSHTools/Info.plist; sourceTree = SOURCE_ROOT; }};
		{entitlements_ref} /* SSHTools.entitlements */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.entitlements; path = SSHTools/SSHTools.entitlements; sourceTree = SOURCE_ROOT; }};
		{product_ref} /* SSHTools.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = SSHTools.app; sourceTree = BUILT_PRODUCTS_DIR; }};
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		{frameworks_phase} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{citadel_build} /* Citadel in Frameworks */,
				{swiftterm_build} /* SwiftTerm in Frameworks */,
				{niocore_build} /* NIOCore in Frameworks */,
				{niossh_build} /* NIOSSH in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		{group_root} = {{
			isa = PBXGroup;
			children = (
				{group_sources} /* SSHTools */,
				{group_products} /* Products */,
			);
			sourceTree = "<group>";
		}};
		{group_sources} /* SSHTools */ = {{
			isa = PBXGroup;
			children = (
{source_children}
				{assets_ref} /* Assets.xcassets */,
				{info_ref} /* Info.plist */,
				{entitlements_ref} /* SSHTools.entitlements */,
			);
			name = SSHTools;
			sourceTree = "<group>";
		}};
		{group_products} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{product_ref} /* SSHTools.app */,
			);
			name = Products;
			sourceTree = "<group>";
		}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{target_id} /* SSHTools */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {target_config_list} /* Build configuration list for PBXNativeTarget "SSHTools" */;
			buildPhases = (
				{sources_phase} /* Sources */,
				{frameworks_phase} /* Frameworks */,
				{resources_phase} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = SSHTools;
			packageProductDependencies = (
				{citadel_product} /* Citadel */,
				{swiftterm_product} /* SwiftTerm */,
				{niocore_product} /* NIOCore */,
				{niossh_product} /* NIOSSH */,
			);
			productName = SSHTools;
			productReference = {product_ref} /* SSHTools.app */;
			productType = "com.apple.product-type.application";
		}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{project_id} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1600;
				LastUpgradeCheck = 1600;
				TargetAttributes = {{
					{target_id} = {{
						CreatedOnToolsVersion = 16.0;
					}};
				}};
			}};
			buildConfigurationList = {project_config_list} /* Build configuration list for PBXProject "SSHTools" */;
			compatibilityVersion = "Xcode 14.0";
			developmentRegion = "zh-Hans";
			hasScannedForEncodings = 0;
			knownRegions = (
				"zh-Hans",
				en,
				Base,
			);
			mainGroup = {group_root};
			packageReferences = (
				{citadel_pkg} /* XCRemoteSwiftPackageReference "Citadel" */,
				{swiftterm_pkg} /* XCRemoteSwiftPackageReference "SwiftTerm" */,
				{nio_pkg} /* XCRemoteSwiftPackageReference "swift-nio" */,
				{niossh_pkg} /* XCRemoteSwiftPackageReference "swift-nio-ssh" */,
			);
			productRefGroup = {group_products} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{target_id} /* SSHTools */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		{resources_phase} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{assets_build} /* Assets.xcassets in Resources */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{sources_phase} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{chr(10).join(source_entries)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
		{project_debug} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = dwarf;
				ENABLE_TESTABILITY = YES;
				MACOSX_DEPLOYMENT_TARGET = 15.0;
				ONLY_ACTIVE_ARCH = YES;
				SDKROOT = macosx;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
				SWIFT_STRICT_CONCURRENCY = complete;
				SWIFT_VERSION = 5.0;
			}};
			name = Debug;
		}};
		{project_release} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
				MACOSX_DEPLOYMENT_TARGET = 15.0;
				SDKROOT = macosx;
				SWIFT_COMPILATION_MODE = wholemodule;
				SWIFT_STRICT_CONCURRENCY = complete;
				SWIFT_VERSION = 5.0;
			}};
			name = Release;
		}};
		{target_debug} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
				ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
				CODE_SIGN_ENTITLEMENTS = SSHTools/SSHTools.entitlements;
				CODE_SIGN_STYLE = Automatic;
				COMBINE_HIDPI_IMAGES = YES;
				CURRENT_PROJECT_VERSION = 1;
				ENABLE_APP_SANDBOX = NO;
				ENABLE_HARDENED_RUNTIME = YES;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = SSHTools/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/../Frameworks",
				);
				MACOSX_DEPLOYMENT_TARGET = 15.0;
				MARKETING_VERSION = 0.1.0;
				PRODUCT_BUNDLE_IDENTIFIER = com.shtools.ssh-tools;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SWIFT_EMIT_LOC_STRINGS = YES;
				SWIFT_STRICT_CONCURRENCY = complete;
				SWIFT_VERSION = 5.0;
			}};
			name = Debug;
		}};
		{target_release} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
				ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
				CODE_SIGN_ENTITLEMENTS = SSHTools/SSHTools.entitlements;
				CODE_SIGN_STYLE = Automatic;
				COMBINE_HIDPI_IMAGES = YES;
				CURRENT_PROJECT_VERSION = 1;
				ENABLE_APP_SANDBOX = NO;
				ENABLE_HARDENED_RUNTIME = YES;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = SSHTools/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/../Frameworks",
				);
				MACOSX_DEPLOYMENT_TARGET = 15.0;
				MARKETING_VERSION = 0.1.0;
				PRODUCT_BUNDLE_IDENTIFIER = com.shtools.ssh-tools;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SWIFT_EMIT_LOC_STRINGS = YES;
				SWIFT_STRICT_CONCURRENCY = complete;
				SWIFT_VERSION = 5.0;
			}};
			name = Release;
		}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		{project_config_list} /* Build configuration list for PBXProject "SSHTools" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{project_debug} /* Debug */,
				{project_release} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{target_config_list} /* Build configuration list for PBXNativeTarget "SSHTools" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{target_debug} /* Debug */,
				{target_release} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
/* End XCConfigurationList section */

/* Begin XCRemoteSwiftPackageReference section */
		{citadel_pkg} /* XCRemoteSwiftPackageReference "Citadel" */ = {{
			isa = XCRemoteSwiftPackageReference;
			repositoryURL = "https://github.com/orlandos-nl/Citadel.git";
			requirement = {{
				kind = exactVersion;
				version = 0.12.1;
			}};
		}};
		{swiftterm_pkg} /* XCRemoteSwiftPackageReference "SwiftTerm" */ = {{
			isa = XCRemoteSwiftPackageReference;
			repositoryURL = "https://github.com/migueldeicaza/SwiftTerm.git";
			requirement = {{
				kind = exactVersion;
				version = 1.18.0;
			}};
		}};
		{nio_pkg} /* XCRemoteSwiftPackageReference "swift-nio" */ = {{
			isa = XCRemoteSwiftPackageReference;
			repositoryURL = "https://github.com/apple/swift-nio.git";
			requirement = {{
				kind = upToNextMajorVersion;
				minimumVersion = 2.81.0;
			}};
		}};
		{niossh_pkg} /* XCRemoteSwiftPackageReference "swift-nio-ssh" */ = {{
			isa = XCRemoteSwiftPackageReference;
			repositoryURL = "https://github.com/Wellz26/swift-nio-ssh.git";
			requirement = {{
				kind = versionRange;
				minimumVersion = 0.3.4;
				maximumVersion = 0.4.0;
			}};
		}};
/* End XCRemoteSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
		{citadel_product} /* Citadel */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {citadel_pkg} /* XCRemoteSwiftPackageReference "Citadel" */;
			productName = Citadel;
		}};
		{swiftterm_product} /* SwiftTerm */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {swiftterm_pkg} /* XCRemoteSwiftPackageReference "SwiftTerm" */;
			productName = SwiftTerm;
		}};
		{niocore_product} /* NIOCore */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {nio_pkg} /* XCRemoteSwiftPackageReference "swift-nio" */;
			productName = NIOCore;
		}};
		{niossh_product} /* NIOSSH */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {niossh_pkg} /* XCRemoteSwiftPackageReference "swift-nio-ssh" */;
			productName = NIOSSH;
		}};
/* End XCSwiftPackageProductDependency section */
	}};
	rootObject = {project_id} /* Project object */;
}}
"""

PROJECT_DIR.mkdir(exist_ok=True)
(PROJECT_DIR / "project.pbxproj").write_text(pbxproj, encoding="utf-8")
print(f"已写入 {PROJECT_DIR / 'project.pbxproj'}，源文件 {len(swift_files)} 个")
