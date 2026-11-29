"sys messages for packaged applications (STAGE5-PACKAGING-NOTES). Outside a packaged app:"
sys isBundledApp.
"=> false"
"Not packaged: the base directory of relative paths (an existing directory)."
sys resourcePath isString.
"=> true"
NSFileManager defaultManager fileExistsAtPath: sys resourcePath.
"=> true"
