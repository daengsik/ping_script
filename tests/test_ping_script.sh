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
"-4 -n 1 -w 1000 $host")
	case $host in
	127.0.0.1) echo "Reply from $host: bytes=32 time<1ms TTL=128" ;;
	10.9.9.9) echo "Reply from 10.0.0.1: Destination host unreachable." ;;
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
expect_file "Windows needs TTL= for OK" w.csv "${header}1,127.0.0.1,a,OK\n2,10.9.9.9,b,FAIL\n3,10.0.0.3,c,FAIL\n"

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

echo "failures: $failures"
[[ $failures == 0 ]]
