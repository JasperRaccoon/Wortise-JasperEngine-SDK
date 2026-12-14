"""Generate an isolated runner using the actual JasperEngine Objective-C bridge and Wortise SPM product."""
import os
import plistlib
from pathlib import Path

here = Path(__file__).resolve().parent
engine = Path(os.environ["JASPER_ENGINE"]) / "platform" / "apple"
sdk = here.parents[1] / "plugins" / "native" / "Wortise" / "ios"
root = here / "build"
project = root / "WortiseTests.xcodeproj"
project.mkdir(parents=True, exist_ok=True)
objects = {}


def obj(isa, **attrs):
    uid = f"{len(objects) + 1:024X}"
    objects[uid] = {"isa": isa, **attrs}
    return uid


def configs(**settings):
    debug = obj("XCBuildConfiguration", name="Debug", buildSettings=settings)
    return obj("XCConfigurationList", buildConfigurations=[debug],
               defaultConfigurationIsVisible=0, defaultConfigurationName="Debug")


def group(files, name):
    return obj("PBXGroup", children=files, sourceTree="<group>", name=name)


sources, refs = [], []
for path in [engine / "JasperNative.m", here / "Capture.m", here / "BridgeTests.swift", *sorted(sdk.glob("*.swift"))]:
    assert path.is_file(), path
    ref = obj("PBXFileReference", path=str(path.absolute()), sourceTree="<absolute>",
              lastKnownFileType="sourcecode.swift" if path.suffix == ".swift" else "sourcecode.c.objc")
    refs.append(ref)
    sources.append(obj("PBXBuildFile", fileRef=ref))

package = obj("XCRemoteSwiftPackageReference",
              repositoryURL="https://github.com/wortise/wortise-ios-sdk-spm.git",
              requirement={"kind": "upToNextMajorVersion", "minimumVersion": "1.8.1"})
product = obj("XCSwiftPackageProductDependency", package=package, productName="WortiseSDK")
app = obj("PBXFileReference", explicitFileType="wrapper.application",
          path="WortiseTests.app", sourceTree="BUILT_PRODUCTS_DIR")
products = group([app], "Products")
settings = configs(PRODUCT_BUNDLE_IDENTIFIER="io.jasper.wortise.tests", PRODUCT_NAME="WortiseTests",
                   SDKROOT="iphoneos", SUPPORTED_PLATFORMS="iphonesimulator iphoneos",
                   IPHONEOS_DEPLOYMENT_TARGET="15.0", TARGETED_DEVICE_FAMILY="1,2",
                   INFOPLIST_FILE=str(here / "Info.plist"), SWIFT_VERSION="5.0",
                   HEADER_SEARCH_PATHS=['"'+str(engine)+'"'], CLANG_ENABLE_MODULES="YES",
                   SWIFT_OBJC_BRIDGING_HEADER=str(here / "Capture.h"),
                   CLANG_ENABLE_OBJC_ARC="YES", ENABLE_USER_SCRIPT_SANDBOXING="YES",
                   LD_RUNPATH_SEARCH_PATHS=["$(inherited)", "@executable_path/Frameworks"],
                   OTHER_LDFLAGS=["$(inherited)", "-ObjC"], SWIFT_OPTIMIZATION_LEVEL="-Onone")
target = obj("PBXNativeTarget", name="WortiseTests", productName="WortiseTests",
             productType="com.apple.product-type.application", productReference=app,
             buildConfigurationList=settings, packageProductDependencies=[product],
             buildPhases=[obj("PBXSourcesBuildPhase", files=sources, buildActionMask=2147483647),
                          obj("PBXFrameworksBuildPhase", files=[obj("PBXBuildFile", productRef=product)],
                              buildActionMask=2147483647)], buildRules=[], dependencies=[])
main = obj("PBXProject", targets=[target], packageReferences=[package], projectDirPath="",
           projectRoot="", buildConfigurationList=configs(), mainGroup=group(refs+[products], "Tests"),
           developmentRegion="en", knownRegions=["en"], productRefGroup=products, compatibilityVersion="Xcode 14.0")
(project / "project.pbxproj").write_bytes(plistlib.dumps(
    dict(archiveVersion="1", classes={}, objectVersion="56", objects=objects, rootObject=main)))
