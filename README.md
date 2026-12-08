# PingScript.sh
csv 파일을 참조하여 ping 하고, 결과를 csv 파일에 기록하는 쉘스크립트
<br>
<br>

## 개발목적
> 리눅스/윈도우 환경에서 여러 단말들의 통신 상태를 일괄적으로 확인하고 기록하기 위해 작성

## 지원환경
Linux, Windows(Git Bash, Cygwin). OS는 자동으로 구분합니다.

## 사용법
1. 쉘 스크립트 권한 부여 > **chmod +x ping_script.sh**
2. 스크립트 실행 > **./ping_script.sh [csv 파일]**
3. csv 파일을 생략했다면 입력창에서 지정 > **[TAB]**

개행문자 에러가 발생하면 > **sed -i 's/\r$//' ping_script.sh**

![스크린샷 2024-02-11 110116](https://github.com/daengsik/ping_script/assets/62642918/d6cc1144-e9db-4660-950a-2f3c53f70248)

## CSV 형식
첫 줄은 `INDEX,IP_ADDR` 로 시작해야 합니다.

```
INDEX,IP_ADDR,DESC,RESULT
1,192.168.0.1,gateway,
2,192.168.0.10,"printer, 2F",
```

- 4번째 열에 `OK` 또는 `FAIL` 을 기록합니다. 이 열의 이름은 `RESULT` 이거나 비어 있어야 합니다.
- 5번째 이후의 열은 그대로 둡니다.
- 쉼표가 있는 값은 큰따옴표로 감쌉니다. 값 안의 줄바꿈은 지원하지 않습니다.
- IP가 비어 있는 행은 건너뛰고 결과 칸을 비웁니다.

## 결과
- 모든 ping 이 끝난 뒤에 파일을 기록합니다. 중간에 중단하면 파일은 바뀌지 않습니다.
- 기록하기 전의 파일은 `<파일명>.bak` 으로 저장하며, 실행할 때마다 덮어씁니다.
- 종료 코드는 `0`(모두 OK), `1`(FAIL 있음), `2`(입력 또는 실행 오류)입니다.

## 테스트
**bash tests/test_ping_script.sh** (가짜 ping 을 사용하므로 네트워크가 필요 없습니다.)
