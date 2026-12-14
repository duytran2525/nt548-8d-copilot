import time
from urllib.error import HTTPError
from urllib.request import urlopen

last = None
while True:
    try:
        with urlopen("http://gateway:8080/reports/8", timeout=4) as response:
            code = response.status
    except HTTPError as error:
        code = error.code
    except OSError:
        code = "connection error"
    if code != last:
        print("GET /reports/8", code)
        last = code
    time.sleep(0.4)
