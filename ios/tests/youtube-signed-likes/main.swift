import Foundation

let template = #"""
{"connection_id":"73000000-0000-4000-8000-000000008991","platform":"youtube","display_handle":"example","connection_state":"connected","last_synced_at":null,"sync_state":"ready","failure_code":null,"last_success_at":"2020-02-02T00:00:00Z","video_id":"abcdefghijk","video_url":"https://www.youtube.com/watch?v=abcdefghijk","reporting_period":"28d","period_start":"2020-01-01","period_end":"2020-01-28","view_count":20,"like_count":-2,"comment_count":0,"share_count":0,"estimated_minutes_watched":5,"retrieved_at":"2020-02-01T00:00:00Z","verified":true}
"""#
let row = try JSONDecoder().decode(CreatorYouTubePerformanceRow.self, from: Data(template.utf8))
let accounts = try CreatorYouTubePerformanceParserFixture.parse([row])
precondition(accounts.count == 1 && accounts[0].videos[0].likes == -2)
let bad = template.replacingOccurrences(of: #""view_count":20"#, with: #""view_count":-1"#)
let badRow = try JSONDecoder().decode(CreatorYouTubePerformanceRow.self, from: Data(bad.utf8))
do { _ = try CreatorYouTubePerformanceParserFixture.parse([badRow]); fatalError("negative views accepted") }
catch CreatorYouTubePerformanceServiceError.invalidResponse { }
print("YouTube signed likes parser PASS")
