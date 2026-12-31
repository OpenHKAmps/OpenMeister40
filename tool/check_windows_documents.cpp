// Portable policy fixture. Build with c++ -std=c++17 and run without NDEBUG.
// This checks lexical filtering only. Windows must verify actual file handles,
// Explorer delivery, channel callbacks and shutdown during active I/O.
#include <cassert>
#include <iostream>

#include "../windows/runner/document_policy.h"
#include "../windows/runner/document_product.h"

int main() {
  using namespace documents;
  static_assert(!AcceptsSize(-1) && !AcceptsSize(0) && AcceptsSize(1));
  static_assert(AcceptsSize(4194304) && !AcceptsSize(4194305));
  static_assert(!AcceptsSize(1LL << 33));

  constexpr int product = OPENMEISTER_DOCUMENT_PRODUCT;
  static_assert(product == 40, "Wrong Windows document receiver");
  for (const auto name : {L"Live set.GM40memory", L"A.gm40"}) {
    assert(AcceptsName(name, product) == (product == 40));
  }
  for (const auto name : {L"AMp.gM36", L"a.gm36MEMORY"}) {
    assert(AcceptsName(name, product) == (product == 36));
  }
  assert(AcceptsName(L"J\u00f6rg.SyX", product) == (product != 0));
  assert(AcceptsName(L"example.GMP", product) == (product != 0));
  assert(!AcceptsName(L"track.mid", product));
  assert(!AcceptsName(L"set.syx.exe", product));
  assert(!AcceptsName(L"track", product));

  assert(IsDrivePath(L"C:\\library\\\u6771\u4eac 1.syx"));
  assert(IsDrivePath(L"d:\\Bank.1.gm40memory"));
  for (const auto path : {
           LR"(\\host\share\bank.syx)",
           LR"(\\?\C:\bank.syx)",
           LR"(\\.\pipe\bank.syx)",
           LR"(\\?\UNC\host\share\bank.syx)",
           LR"(\??\device\bank.syx)",
           LR"(C:bank.syx)",
           L"bank.syx",
           LR"(C:\a\..\bank.syx)",
           LR"(C:\folder\file:g.syx)",
           LR"(C:\aux.syx)",
           LR"(C:\CON .gm36)",
           LR"(C:\COM9\a.syx)",
           L"C:\\lpt\u00b9.syx",
           LR"(C:\file?.syx)",
           LR"(C:\NUL.syx)",
           LR"(C:\dir.\a.syx)",
           LR"(C:\x\)",
           L"C:\\file.syx ",
       }) {
    assert(!IsDrivePath(path));
  }
  std::wstring deep = L"C:\\";
  for (int i = 0; i < 256; ++i) deep += L"a\\";
  assert(!IsDrivePath(deep + L"bank.syx"));
  std::cout << "Windows document policy checks passed.\n";
}
