{
  "name": "cxxlink",
  "toolchain": "auto",
  "arch": "arm64-darwin",
  "groups": {
    "src": ["main.cpp"]
  },
  "build": {
    "target": "cxxlink",
    "groups": ["src"]
  },
  "language": "C++11",
  "template": "Program",
  "targets": ["macOS", "TMS320C6747"]
}
