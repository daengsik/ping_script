#!/bin/bash
# 가짜 ping 으로 ping_script.sh 의 동작을 확인한다. 네트워크는 사용하지 않는다.
# 실행: bash tests/test_ping_script.sh

script=$(cd "$(dirname "$0")/../ping_script" && pwd)/ping_script.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"

# 127.0.0.1 은 응답, 10.9.9.9 는 Windows 의 "unreachable + 종료 코드 0", 나머지는 무응답
cat >"$work/bin/ping" <<'EOF'
#!/bin/bash
host=${!#}
[[ -n $PING_DELAY ]] && sleep "$PING_DELAY"
case "$*" in
"-c 1 -W 1 $host") [[ $host == 127.0.0.1 ]] ;;
"-n 1 -w 1000 $host")
	case $host in
	127.0.0.1) echo "Reply from $host: bytes=32 time<1ms TTL=128" ;;
	::1 | v6only.example) echo "Reply from ::1: time<1ms" ;;
	fe80::1) echo "fe80::1의 응답: 시간=3ms" ;;
	10.9.9.9 | 2001:db8::5)
		echo "Reply from 10.0.0.1: Destination host unreachable."
		echo "    Minimum = 0ms, Maximum = 0ms, Average = 0ms" ;;
	*) echo "Request timed out."; exit 1 ;;
	esac ;;
*) echo "unexpected ping args: $*" >&2; exit 2 ;;
esac
EOF
chmod +x "$work/bin/ping"
PATH=$work/bin:$PATH
cd "$work" || exit 1

failures=0
check() { # 이름 기대값 실제값
	if [[ $2 == "$3" ]]; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		printf '     expected: %q\n     actual:   %q\n' "$2" "$3"
		failures=$((failures + 1))
	fi
}
# 파일명을 표준 입력으로도 넘겨, 인자를 읽지 않는 이전 버전도 같은 파일을 처리하게 한다.
run() { printf '%s\n' "$1" | OSTYPE=${os:-linux-gnu} bash "$script" "$1" >out 2>&1; }
content() { od -An -c "$1"; }
expect_file() { # 이름 파일 printf형식
	# shellcheck disable=SC2059
	printf "$3" >expected
	check "$1" "$(content expected)" "$(content "$2")"
}
header='INDEX,IP_ADDR,DESC,RESULT\n'

printf "${header}1,127.0.0.1,a,\n2,10.0.0.2,b,OK\n" >a.csv
cp a.csv a.orig
run a.csv
check "exit 1 when a host fails" 1 $?
expect_file "records OK and FAIL, keeps header" a.csv "${header}1,127.0.0.1,a,OK\n2,10.0.0.2,b,FAIL\n"
check "backup holds the original" "$(content a.orig)" "$(content a.csv.bak)"

printf "${header}1,127.0.0.1,a,\n" >b.csv
run b.csv
check "exit 0 when every host answers" 0 $?

OSTYPE=linux-gnu bash "$script" b.csv </dev/null >out 2>&1
check "takes the path as an argument" 0 $?

printf "${header}1,127.0.0.1,a,\n2,127.0.0.1,last," >c.csv
run c.csv
expect_file "keeps a last line without newline" c.csv "${header}1,127.0.0.1,a,OK\n2,127.0.0.1,last,OK\n"

printf '# notes\nsecond, line\n' >notes.txt
cp notes.txt notes.orig
run notes.txt
check "exit 2 for a non-CSV file" 2 $?
check "leaves a non-CSV file alone" "$(content notes.orig)" "$(content notes.txt)"
check "makes no backup for a rejected file" no "$([[ -e notes.txt.bak ]] && echo yes || echo no)"

printf 'INDEX,IP_ADDR,DESC,RESULT,OWNER\n1,127.0.0.1,"web, ""main""",,kim\n' >d.csv
run d.csv
expect_file "keeps quoted commas and extra columns" d.csv 'INDEX,IP_ADDR,DESC,RESULT,OWNER\n1,127.0.0.1,"web, ""main""",OK,kim\n'

printf "${header}1,127.0.0.1,\"open,\n" >e.csv
cp e.csv e.orig
run e.csv
check "exit 2 for an unterminated quote" 2 $?
check "leaves an unparsable file alone" "$(content e.orig)" "$(content e.csv)"

printf 'INDEX,IP_ADDR,DESC,SKIP\n1,127.0.0.1,a,\n' >f.csv
run f.csv
expect_file "repairs a SKIP header" f.csv "${header}1,127.0.0.1,a,OK\n"

printf 'INDEX,IP_ADDR,DESC\n1,127.0.0.1,a\n' >g.csv
run g.csv
expect_file "adds the RESULT column" g.csv "${header}1,127.0.0.1,a,OK\n"

printf '\xef\xbb\xbfINDEX,IP_ADDR,DESC\r\n1, 127.0.0.1 ,a\r\n\r\n2,"127.0.0.1",b\r\n' >h.csv
run h.csv
check "exit 0 with BOM, CRLF and blank line" 0 $?
expect_file "keeps BOM, CRLF and blank line" h.csv '\xef\xbb\xbfINDEX,IP_ADDR,DESC,RESULT\r\n1, 127.0.0.1 ,a,OK\r\n\r\n2,"127.0.0.1",b,OK\r\n'

printf "${header}1,127.0.0.1,\xc7\xc1\xb8\xb0\xc5\xcd,\n" >cp949.csv
LC_ALL=C.UTF-8 run cp949.csv
expect_file "reads a CP949 file under a UTF-8 locale" cp949.csv "${header}1,127.0.0.1,\xc7\xc1\xb8\xb0\xc5\xcd,OK\n"

printf "${header}1,,spare,\n2,-f,option,\n" >i.csv
run i.csv
expect_file "skips rows without a usable address" i.csv "${header}1,,spare,\n2,-f,option,\n"

printf "${header}1,127.0.0.1,a,\n" >m.csv
chmod 644 m.csv
run m.csv
check "keeps the file mode" 644 "$(stat -c %a m.csv)"

printf "${header}1,127.0.0.1,a,\n" >real.csv
ln -s real.csv link.csv
run link.csv
check "keeps the symlink" yes "$([[ -L link.csv ]] && echo yes || echo no)"
expect_file "writes through the symlink" real.csv "${header}1,127.0.0.1,a,OK\n"

printf "${header}1,127.0.0.1,a,\n2,10.9.9.9,b,\n3,10.0.0.3,c,\n" >w.csv
os=msys run w.csv
expect_file "Windows needs a real reply for OK" w.csv "${header}1,127.0.0.1,a,OK\n2,10.9.9.9,b,FAIL\n3,10.0.0.3,c,FAIL\n"

printf "${header}1,::1,a,\n2,v6only.example,b,\n3,fe80::1,c,\n4,2001:db8::5,d,\n" >w6.csv
os=msys run w6.csv
expect_file "Windows reads IPv6 replies" w6.csv "${header}1,::1,a,OK\n2,v6only.example,b,OK\n3,fe80::1,c,OK\n4,2001:db8::5,d,FAIL\n"

os=darwin22 run b.csv
check "exit 2 on an unsupported OS" 2 $?

{
	printf "$header"
	for n in {1..70}; do printf '%s,%s,d,\n' "$n" "$([[ $((n % 3)) == 0 ]] && echo 10.0.0.1 || echo 127.0.0.1)"; done
} >many.csv
run many.csv
check "keeps row order across batches" "$(for n in {1..70}; do [[ $((n % 3)) == 0 ]] && echo "$n FAIL" || echo "$n OK"; done)" "$(awk -F, 'NR>1 {print $1, $4}' many.csv)"

for name in 'my hosts.csv' 'back\slash.csv'; do
	printf "${header}1,127.0.0.1,a,\n" >"$name"
done
printf '%s\n' 'my\ hosts.csv' | OSTYPE=linux-gnu bash "$script" >out 2>&1
check "prompt accepts an escaped space" 0 $?
printf '%s\n' 'back\slash.csv' | OSTYPE=linux-gnu bash "$script" >out 2>&1
check "prompt keeps a literal backslash" 0 $?

printf "${header}1,127.0.0.1,a,\n" >k.csv
cp k.csv k.orig
PING_DELAY=2 OSTYPE=linux-gnu timeout 0.5 bash "$script" k.csv >out 2>&1
check "an interrupted run leaves the file alone" "$(content k.orig)" "$(content k.csv)"

# 파일 크기 제한(1KiB)으로 결과를 쓰는 도중에 실패시킨다.
{
	printf 'INDEX,IP_ADDR,DESC\n'
	for n in {10..29}; do printf '%s,127.0.0.1,%036d\n' "$n" 0; done
} >full.csv
cp full.csv full.orig
(ulimit -f 1 && OSTYPE=linux-gnu bash "$script" full.csv </dev/null >/dev/null 2>&1)
check "a failed write leaves the file whole" "$(content full.orig)" "$(content full.csv)"

mkdir empty
PATH=$work/empty OSTYPE=linux-gnu "$BASH" "$script" b.csv </dev/null >out 2>&1
check "exit 2 when ping is missing" 2 $?
check "records nothing when ping is missing" 0 "$(grep -c 'RESULT:' out)"

printf 'INDEX,IP_ADDR,DESC,OWNER\n1,127.0.0.1,a,kim\n' >owner.csv
cp owner.csv owner.orig
run owner.csv
check "exit 2 when column 4 is not RESULT" 2 $?
check "leaves another 4th column alone" "$(content owner.orig)" "$(content owner.csv)"

printf "${header}1,127.0.0.1, \"p, 2F\" ,,x\n" >q.csv
run q.csv
expect_file "reads blanks around a quoted field" q.csv "${header}1,127.0.0.1, \"p, 2F\" ,OK,x\n"
printf "${header}1,127.0.0.1, \"p, 2F\",\n" >q2.csv
run q2.csv
expect_file "keeps a quoted field after a blank" q2.csv "${header}1,127.0.0.1, \"p, 2F\",OK\n"

printf 'INDEX,IP_ADDR,DESC,RESULT\r1,127.0.0.1,a,\r' >cr.csv
run cr.csv
check "exit 2 for CR-only line endings" 2 $?

printf "${header}1,,spare,OK\n" >stale.csv
run stale.csv
expect_file "clears the old result of a skipped row" stale.csv "${header}1,,spare,\n"

echo "failures: $failures"
[[ $failures == 0 ]]
