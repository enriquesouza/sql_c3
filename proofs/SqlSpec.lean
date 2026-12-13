import SqlSpec.Emit
import SqlSpec.Integers
import SqlSpec.Timestamps
import SqlSpec.Arrays
import SqlSpec.OtherText
namespace SqlSpec
def allGenerated : List (String × String) :=
  SqlSpec.Integers.generated ++
  SqlSpec.Timestamps.generated ++
  SqlSpec.Arrays.generated ++
  SqlSpec.OtherText.generated
end SqlSpec
