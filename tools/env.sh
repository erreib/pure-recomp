# Source this (or let tools/* source it) before building anything in pure-recomp.
export PURE_ROOT="${PURE_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)}"
case "$(uname -s)" in
MINGW*|MSYS*)
  # Windows under Git Bash (task 054, docs/setup.md "Windows"). The compilers come from CMakePresets.json's win-x64
  # preset (clang-cl); here only the PATH so cmake, ninja (the VS Build Tools' copies), clang-cl and ccache (the
  # winget alias) resolve. No Homebrew, no CC/CXX: clang-cl is not a drop-in `cc`, and FFmpeg comes prebuilt.
  _vs="/c/Program Files (x86)/Microsoft Visual Studio/2022/BuildTools"
  _la="$(cygpath -u "$LOCALAPPDATA")"
  # ccache's winget folder carries its version (4.14.1 before the rig's reinstall of 2026-11-12, 4.14.4 after): the
  # newest one. Python 3.12 from winget (python.org's build) ships python.exe only; docs/setup.md puts a python3.exe
  # copy beside it, which this PATH entry puts before the Store's empty python3 alias in WindowsApps.
  _cc=$(ls -d "$_la"/Microsoft/WinGet/Packages/Ccache.Ccache_*/ccache-*-windows-x86_64 2>/dev/null | sort -V | tail -1)
  export PATH="$_vs/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin:$_vs/Common7/IDE/CommonExtensions/Microsoft/CMake/Ninja:/c/Program Files/LLVM/bin:${_cc:+$_cc:}$_la/Programs/Python/Python312:$PATH"
  unset _vs _la _cc
  export VULKAN_SDK="${VULKAN_SDK:-C:/VulkanSDK/1.4.363.0}"
  # Python writes files and stdout in the locale encoding, cp1252 here, which cannot hold every character the game
  # prints (the menu dump's U+0393, the Controls tab's U+25B3). The Mac is UTF-8 everywhere; make Python match.
  export PYTHONUTF8=1
  export CCACHE_DIR="${CCACHE_DIR:-$HOME/.cache/pure-recomp/ccache}"   # one cache for every checkout and worktree
  ;;
*)
  export CC=/usr/bin/clang
  export CXX=/usr/bin/clang++
  export PATH="/opt/homebrew/bin:/opt/homebrew/opt/openjdk@21/bin:$PATH"
  export CCACHE_DIR="${CCACHE_DIR:-$HOME/dev/pure-recomp/.ccache}"   # the main checkout's, shared by every worktree
  export HOMEBREW_NO_AUTO_UPDATE=1
  export GHIDRA_HOME="${GHIDRA_HOME:-$(/opt/homebrew/bin/brew --prefix ghidra 2>/dev/null)/libexec}"
  ;;
esac
# Worktrees share one cache: with a base dir, ccache rewrites absolute paths under the checkout so an object compiled
# in ~/dev/pure-recomp is a hit in /tmp/pure-wt (the corpus is 144 units, 8 minutes cold).
export CCACHE_BASEDIR="$PURE_ROOT"
export CCACHE_NOHASHDIR=1
# PURE_MALLOC_DEBUG=1 (task 015): macOS's malloc checks for the game runs started from this shell. Freed blocks are
# filled with 0x55 (MallocScribble), so a write or a free through a dangling pointer usually fails on the spot, in the
# guilty call, instead of damaging a free list that is only noticed later; new blocks are filled with 0xAA, large
# blocks get guard pages, and the heap is checked every 1000 operations (aborting, so a crash report has the stack).
# Every program the shell starts inherits them, the compiler too, so scope it to the run with a subshell:
#   (PURE_MALLOC_DEBUG=1 . tools/env.sh; tools/run_boot.py --script out/x/route.txt --frames N out/x/run.log)
# A race to frame 6045 runs at about its normal speed with all of them on.
if [ "${PURE_MALLOC_DEBUG:-0}" != 0 ]; then
  export MallocScribble=1 MallocPreScribble=1 MallocGuardEdges=1
  export MallocCheckHeapStart=1000 MallocCheckHeapEach=1000 MallocCheckHeapAbort=1
fi
