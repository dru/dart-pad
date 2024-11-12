from http.server import HTTPServer, SimpleHTTPRequestHandler

class CORSRequestHandler(SimpleHTTPRequestHandler):
    def end_headers(self):
        # Add CORS headers
        self.send_header('Access-Control-Allow-Origin', '*')
        self.send_header('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
        self.send_header('Access-Control-Allow-Headers', 'x-requested-with, content-type')
        super().end_headers()

if __name__ == '__main__':
    # Run the server on port 8000 (or any port you prefer)
    port = 8000
    httpd = HTTPServer(('0.0.0.0', port), CORSRequestHandler)
    print(f"Serving on port {port} with CORS enabled")
    httpd.serve_forever()