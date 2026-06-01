#!/bin/bash

set -u

cd /home/xiangshan || exit 1

export MILL_VERSION="$(cat .mill-version)"
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"

rm -rf out

mkdir -p src/test/scala/xiangshan/backend/rename
cat > src/test/scala/xiangshan/backend/rename/FreeListAvailabilityTest.scala <<'EOF'
package xiangshan.backend.rename

import chisel3._
import chiseltest._
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.must.Matchers
import top.Parameters
import xiangshan._

class FreeListAvailabilityTest extends AnyFlatSpec with ChiselScalatestTester with Matchers with HasXSParameter {
  behavior of "FreeList"

  it should "stop allocating when fewer than RenameWidth registers remain" in {
    Parameters.set(Parameters.simParameters)

    test(new FreeList) { c =>
      c.io.redirect.valid.poke(false.B)

      for (i <- 0 until RenameWidth) {
        c.io.allocReqs(i).poke(false.B)
        c.io.cpReqs(i).valid.poke(false.B)
        c.io.cpReqs(i).bits.flag.poke(false.B)
        c.io.cpReqs(i).bits.value.poke(0.U)
      }

      for (i <- 0 until CommitWidth) {
        c.io.deallocReqs(i).poke(false.B)
        c.io.deallocPregs(i).poke(0.U)
      }

      def request(count: Int): Unit = {
        for (i <- 0 until RenameWidth) {
          c.io.allocReqs(i).poke((i < count).B)
        }
        c.clock.step(1)
      }

      for (_ <- 0 until 15) {
        request(RenameWidth)
      }
      request(1)

      for (i <- 0 until RenameWidth) {
        c.io.allocReqs(i).poke(false.B)
      }
      c.clock.step(1)

      for (i <- 0 until RenameWidth) {
        c.io.canAlloc(i).expect(false.B)
      }
    }
  }
}
EOF

status=0

echo "HWE_BENCH_RESULTS_START"
if timeout 1100s mill -i XiangShan.test.testOnly -o -s xiangshan.backend.rename.FreeListAvailabilityTest; then
  echo "TEST: freelist_availability ... PASS"
else
  status=$?
  echo "TEST: freelist_availability ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"