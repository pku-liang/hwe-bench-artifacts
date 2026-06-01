#!/bin/bash
set -uo pipefail

cd /home/xiangshan

TEST_NAME="frontend_tl_user_fields_contract"
TEST_FILE="src/test/scala/xiangshan/frontend/FrontendTLUserFieldsContractTest.scala"
TEST_TARGET="xiangshan.frontend.FrontendTLUserFieldsContractTest"
MILL_VERSION="$(tr -d '\n' < .mill-version)"
MILL_BIN="/tools/mill/bin/mill-$MILL_VERSION"

mkdir -p "$(dirname "$TEST_FILE")"
cat > "$TEST_FILE" <<'EOF'
package xiangshan.frontend

import coupledL2.{MemBackTypeMM, MemPageTypeNC}
import freechips.rocketchip.diplomacy.LazyModule
import freechips.rocketchip.util.BundleFieldBase
import huancun.{AliasKey, PrefetchKey}
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.should.Matchers
import top.DefaultConfig
import utility.ReqSourceKey
import xiangshan.{XSCoreParamsKey, XSTileKey}
import xiangshan.frontend.icache.ICache
import xiangshan.frontend.instruncache.{InstrUncache, InstrUncacheReq}

class FrontendTLUserFieldsContractTest extends AnyFlatSpec with Matchers {
  private val defaultConfig = new DefaultConfig
  private implicit val p: org.chipsalliance.cde.config.Parameters = defaultConfig.alterPartial {
    case XSCoreParamsKey => defaultConfig(XSTileKey).head
  }

  private def fieldNames(fields: Seq[BundleFieldBase]): Seq[String] = fields.map(_.key.name)

  private def fieldWidth(fields: Seq[BundleFieldBase], name: String): Int =
    fields.collectFirst { case field if field.key.name == name => field.data.getWidth }.getOrElse(-1)

  behavior of "Frontend TL user field contract"

  it should "declare the instruction uncache request metadata bundle" in {
    val req = new InstrUncacheReq
    req.elements.keySet should contain("memBackTypeMM")
    req.elements.keySet should contain("memPageTypeNC")
  }

  it should "advertise instruction uncache tilelink user fields" in {
    val instrUncache = LazyModule(new InstrUncache())
    val names = fieldNames(instrUncache.clientParameters.requestFields)

    names should contain(MemBackTypeMM.name)
    names should contain(MemPageTypeNC.name)
  }

  it should "advertise the icache tilelink user fields expected by L2" in {
    val icache = LazyModule(new ICache())
    val reqFields = icache.clientParameters.requestFields
    val names = fieldNames(reqFields)

    names should contain(ReqSourceKey.name)
    names should contain(MemBackTypeMM.name)
    names should contain(AliasKey.name)
    names should not contain PrefetchKey.name
    fieldWidth(reqFields, AliasKey.name) shouldBe 2
  }
}
EOF

echo "HWE_BENCH_RESULTS_START"
rm -rf out/xiangshan/test

set +e
timeout --foreground 1100s "$MILL_BIN" -i --ticker false xiangshan.test.testOnly "$TEST_TARGET"
rc=$?
set -e

if [ "$rc" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi

echo "HWE_BENCH_RESULTS_END"
exit "$rc"
