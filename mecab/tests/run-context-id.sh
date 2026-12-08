#!/bin/sh

set -eu

tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/mecab-context-id.XXXXXX")
trap 'rm -rf "$tmpdir"' 0
trap 'exit 1' 1 2 15

# Create a minimal non-square dictionary with matrix dimensions (R=4, L=2):
#   R = matrix.left_size()  = 4 -> valid right-context IDs (rcAttr) are [0, 4)
#   L = matrix.right_size() = 2 -> valid left-context IDs  (lcAttr) are [0, 2)
create_base_dic() {
  dir="$1"
  mkdir -p "$dir"

  cat > "$dir/dicrc" <<'EOF'
cost-factor = 800
bos-feature = BOS/EOS
eval-size = 1
unk-eval-size = 1
config-charset = utf8
output-format-type = simple
node-format-simple = %m\t%H\t%phl\t%phr\t%pC\n
unk-format-simple = %m\t%H\t%phl\t%phr\t%pC\n
eos-format-simple = EOS\n
EOF

  cat > "$dir/char.def" <<'EOF'
DEFAULT 1 0 0
SPACE   0 1 0
0x0020 SPACE
EOF

  cat > "$dir/unk.def" <<'EOF'
DEFAULT,0,0,8000,UNK
SPACE,0,0,8000,SPACE
EOF

  cat > "$dir/rewrite.def" <<'EOF'
[unigram rewrite]
*  $1

[left rewrite]
*  $1

[right rewrite]
*  $1
EOF

  cat > "$dir/feature.def" <<'EOF'
UNIGRAM U00:%F[0]
BIGRAM B00:%L[0]/%R[0]
EOF

  cat > "$dir/matrix.def" <<'EOF'
4 2
0 0 0
0 1 10
1 0 20
1 1 30
2 0 40
2 1 50
3 0 60
3 1 70
EOF

  cat > "$dir/dic.csv" <<'EOF'
a,1,2,100,A
b,1,3,200,B
ab,1,2,150,A
EOF
}

build_sys_dic() {
  dir="$1"
  ../src/mecab-dict-index -d "$dir" -o "$dir" -f utf8 -t utf8 > "$dir/build.log"
}

# 1. Non-square matrix with 1-to-1 context ID files (like UniDic 2.3.0 / 202512).
dic1="$tmpdir/dic_nonsquare"
create_base_dic "$dic1"
cat > "$dic1/left-id.def" <<'EOF'
0 BOS/EOS
1 A
EOF
cat > "$dic1/right-id.def" <<'EOF'
0 BOS/EOS
1 R1
2 A
3 B
EOF
build_sys_dic "$dic1"

cat > "$tmpdir/user_auto.csv" <<'EOF'
gamma,-1,-1,150,A
EOF
cat > "$tmpdir/user_explicit.csv" <<'EOF'
gamma,1,2,150,A
EOF

../src/mecab-dict-index -d "$dic1" -u "$tmpdir/user1_auto.dic" \
  -f utf8 -t utf8 "$tmpdir/user_auto.csv" > "$tmpdir/user1_auto.log"
../src/mecab-dict-index -d "$dic1" -u "$tmpdir/user1_explicit.dic" \
  -f utf8 -t utf8 "$tmpdir/user_explicit.csv" > "$tmpdir/user1_explicit.log"
cmp "$tmpdir/user1_auto.dic" "$tmpdir/user1_explicit.dic"

printf 'gamma\n' | ../src/mecab -r /dev/null -d "$dic1" -u "$tmpdir/user1_auto.dic" \
  > "$tmpdir/parse1.out"
printf 'gamma\tA\t1\t2\t10\nEOS\n' > "$tmpdir/parse1.expected"
tr -d '\r' < "$tmpdir/parse1.out" | diff "$tmpdir/parse1.expected" -

# 2. Non-square matrix with shared context IDs (like UniDic 3.1.0).
dic2="$tmpdir/dic_shared"
create_base_dic "$dic2"
cat > "$dic2/left-id.def" <<'EOF'
0 BOS/EOS
1 A
1 B
EOF
cat > "$dic2/right-id.def" <<'EOF'
0 BOS/EOS
1 R1
2 A
3 B
3 C
EOF
build_sys_dic "$dic2"

cat > "$tmpdir/user2_auto.csv" <<'EOF'
delta,-1,-1,120,B
EOF
cat > "$tmpdir/user2_explicit.csv" <<'EOF'
delta,1,3,120,B
EOF

../src/mecab-dict-index -d "$dic2" -u "$tmpdir/user2_auto.dic" \
  -f utf8 -t utf8 "$tmpdir/user2_auto.csv" > "$tmpdir/user2_auto.log"
../src/mecab-dict-index -d "$dic2" -u "$tmpdir/user2_explicit.dic" \
  -f utf8 -t utf8 "$tmpdir/user2_explicit.csv" > "$tmpdir/user2_explicit.log"
cmp "$tmpdir/user2_auto.dic" "$tmpdir/user2_explicit.dic"

printf 'delta\n' | ../src/mecab -r /dev/null -d "$dic2" -u "$tmpdir/user2_auto.dic" \
  > "$tmpdir/parse2.out"
printf 'delta\tB\t1\t3\t10\nEOS\n' > "$tmpdir/parse2.expected"
tr -d '\r' < "$tmpdir/parse2.out" | diff "$tmpdir/parse2.expected" -

# 3. assignUserDictionaryCosts (-a) with non-square matrix and shared context IDs.
seed="$tmpdir/seed"
mkdir -p "$seed"
cp "$dic2/dicrc" "$dic2/char.def" "$dic2/rewrite.def" "$dic2/feature.def" "$seed/"
cat > "$seed/unk.def" <<'EOF'
DEFAULT,0,0,0,UNK
SPACE,0,0,0,SPACE
EOF
cat > "$seed/matrix.def" <<'EOF'
1 1
0 0 0
EOF
cat > "$seed/dic.csv" <<'EOF'
a,0,0,0,A
b,0,0,0,B
ab,0,0,0,A
ab,0,0,0,B
EOF
cat > "$tmpdir/train.corpus" <<'EOF'
a	A
b	B
EOS
ab	A
EOS
ab	A
b	B
EOS
a	A
ab	B
EOS
EOF
../src/mecab-dict-index -d "$seed" -o "$seed" -f utf8 -t utf8 > "$seed/build.log"
../src/mecab-cost-train -c 1.0 -d "$seed" -f 1 "$tmpdir/train.corpus" "$tmpdir/model.bin" \
  > "$tmpdir/train.log"
cat > "$tmpdir/user_assign.csv" <<'EOF'
delta,0,0,0,B
EOF
../src/mecab-dict-index -m "$tmpdir/model.bin" -d "$dic2" -u "$tmpdir/user_assigned.csv" \
  -a "$tmpdir/user_assign.csv" -f utf8 -t utf8 > "$tmpdir/assign.log"
tr -d '\r' < "$tmpdir/user_assigned.csv" | awk -F, '
  NR == 1 && NF == 5 && $1 == "delta" && $2 == "1" && $3 == "3" && $5 == "B" { ok = 1 }
  END { exit !(NR == 1 && ok == 1) }
'

# 4. Out-of-range, negative, and empty context ID files must be rejected by
#    validateContextIDs() in both compile() and assignUserDictionaryCosts(-a).
#    Keep the referenced feature "A" valid and put invalid IDs on an unused
#    feature so that removing validateContextIDs() would let the command pass.
expect_fail() {
  label="$1"
  dir="$2"
  status=0
  ../src/mecab-dict-index -d "$dir" -u "$tmpdir/bad_${label}.dic" \
    -f utf8 -t utf8 "$tmpdir/user_auto.csv" \
    > "$tmpdir/bad_${label}.out" 2> "$tmpdir/bad_${label}.err" || status=$?
  if [ "$status" -eq 0 ]; then
    echo "Expected compile() failure for $label, but succeeded" >&2
    exit 1
  fi
  if [ -e "$tmpdir/bad_${label}.dic" ]; then
    echo "Expected no output dictionary for compile() ($label)" >&2
    exit 1
  fi

  status=0
  ../src/mecab-dict-index -m "$tmpdir/model.bin" -d "$dir" \
    -u "$tmpdir/bad_${label}_assigned.csv" -a "$tmpdir/user_assign.csv" \
    -f utf8 -t utf8 \
    > "$tmpdir/bad_${label}_a.out" 2> "$tmpdir/bad_${label}_a.err" || status=$?
  if [ "$status" -eq 0 ]; then
    echo "Expected assignUserDictionaryCosts(-a) failure for $label, but succeeded" >&2
    exit 1
  fi
  if [ -e "$tmpdir/bad_${label}_assigned.csv" ]; then
    echo "Expected no output CSV for assignUserDictionaryCosts(-a) ($label)" >&2
    exit 1
  fi
}

dic_bad_left="$tmpdir/dic_bad_left"
cp -r "$dic1" "$dic_bad_left"
cat > "$dic_bad_left/left-id.def" <<'EOF'
0 BOS/EOS
1 A
2 UNUSED
EOF
expect_fail "left_oob" "$dic_bad_left"

dic_bad_right="$tmpdir/dic_bad_right"
cp -r "$dic1" "$dic_bad_right"
cat > "$dic_bad_right/right-id.def" <<'EOF'
0 BOS/EOS
1 R1
2 A
3 B
4 UNUSED
EOF
expect_fail "right_oob" "$dic_bad_right"

dic_neg="$tmpdir/dic_neg"
cp -r "$dic1" "$dic_neg"
cat > "$dic_neg/left-id.def" <<'EOF'
0 BOS/EOS
1 A
-1 UNUSED
EOF
expect_fail "left_neg" "$dic_neg"

dic_empty="$tmpdir/dic_empty"
cp -r "$dic1" "$dic_empty"
: > "$dic_empty/left-id.def"
expect_fail "left_empty" "$dic_empty"

dic_missing_right="$tmpdir/dic_missing_right"
cp -r "$dic1" "$dic_missing_right"
cat > "$dic_missing_right/right-id.def" <<'EOF'
0 BOS/EOS
1 R1
2 A
EOF
expect_fail "right_missing" "$dic_missing_right"

# 5. A feature listed twice with different IDs must be rejected by
#    ContextID::open() instead of silently keeping the first line.
#    A duplicate with the same ID is harmless and must still be accepted.
dic_dup_left="$tmpdir/dic_dup_left"
cp -r "$dic1" "$dic_dup_left"
cat > "$dic_dup_left/left-id.def" <<'EOF2'
0 BOS/EOS
1 A
0 A
EOF2
expect_fail "left_dup_conflict" "$dic_dup_left"

dic_dup_right="$tmpdir/dic_dup_right"
cp -r "$dic1" "$dic_dup_right"
cat > "$dic_dup_right/right-id.def" <<'EOF2'
0 BOS/EOS
1 R1
2 A
3 B
1 A
EOF2
expect_fail "right_dup_conflict" "$dic_dup_right"

dic_dup_same="$tmpdir/dic_dup_same"
cp -r "$dic1" "$dic_dup_same"
cat > "$dic_dup_same/right-id.def" <<'EOF2'
0 BOS/EOS
1 R1
2 A
3 B
2 A
EOF2
../src/mecab-dict-index -d "$dic_dup_same" -u "$tmpdir/user_dup_same.dic" \
  -f utf8 -t utf8 "$tmpdir/user_auto.csv" > "$tmpdir/user_dup_same.log"
cmp "$tmpdir/user1_auto.dic" "$tmpdir/user_dup_same.dic"
