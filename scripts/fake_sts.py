"""Local stand-in for AWS STS, used only by scripts/plan-offline.sh.

Some community modules (EKS, Karpenter) read the account ID with
data "aws_caller_identity" during plan, and there is no input to skip it.
With placeholder credentials the real STS rejects that call (403), so offline
plans point the AWS provider's STS endpoint here instead.

It answers every request with a fixed GetCallerIdentity response for the
account ID given as the only argument, prints the port it listens on, and
serves until killed. Standard library only.

Usage: python3 -I scripts/fake_sts.py <12-digit account ID>
"""

import http.server
import sys

account = sys.argv[1]
body = f"""<GetCallerIdentityResponse xmlns="https://sts.amazonaws.com/doc/2011-06-15/">
  <GetCallerIdentityResult>
    <Arn>arn:aws:iam::{account}:user/offline-plan</Arn>
    <UserId>AIDAEXAMPLESTUB00000</UserId>
    <Account>{account}</Account>
  </GetCallerIdentityResult>
  <ResponseMetadata><RequestId>00000000-0000-0000-0000-000000000000</RequestId></ResponseMetadata>
</GetCallerIdentityResponse>
""".encode()


class Handler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        self.send_response(200)
        self.send_header("Content-Type", "text/xml")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


# Port 0: the OS picks a free port, so nothing already running can clash.
server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
print(server.server_address[1], flush=True)
server.serve_forever()
