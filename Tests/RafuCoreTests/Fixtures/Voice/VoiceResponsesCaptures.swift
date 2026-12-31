import Foundation

/// Parts of real streams of the OpenAI Responses API with gpt-6.1-terra,
/// recorded on 2026-12-31 with invented requests. Cut: the instructions, the 61
/// tools, the settings that the API repeats, the padding, and the real IDs. In
/// `view` the small pieces of the arguments after the first 13 are joined.
/// There is no key and no organisation in them.
enum VoiceResponsesCaptures {
    static let text = #"""
        event: response.created
        data: {"type":"response.created","sequence_number":0,"response":{"id":"resp_1","object":"response","status":"in_progress","error":null,"incomplete_details":null,"model":"gpt-6.1-terra","output":[],"usage":null,"store":false,"max_output_tokens":400,"instructions":"cut","tools":[]}}

        event: response.in_progress
        data: {"type":"response.in_progress","sequence_number":1,"response":{"id":"resp_1","object":"response","status":"in_progress","error":null,"incomplete_details":null,"model":"gpt-6.1-terra","output":[],"usage":null,"store":false,"max_output_tokens":400,"instructions":"cut","tools":[]}}

        event: response.output_item.added
        data: {"type":"response.output_item.added","sequence_number":2,"output_index":0,"item":{"type":"message","id":"msg_1","role":"assistant","status":"in_progress","content":[],"phase":"final_answer"}}

        event: response.content_part.added
        data: {"type":"response.content_part.added","sequence_number":3,"item_id":"msg_1","output_index":0,"content_index":0,"part":{"type":"output_text","text":"","annotations":[],"logprobs":[]}}

        event: response.output_text.delta
        data: {"type":"response.output_text.delta","sequence_number":4,"item_id":"msg_1","output_index":0,"content_index":0,"delta":"Four","logprobs":[],"obfuscation":"x"}

        event: response.output_text.delta
        data: {"type":"response.output_text.delta","sequence_number":5,"item_id":"msg_1","output_index":0,"content_index":0,"delta":".","logprobs":[],"obfuscation":"x"}

        event: response.output_text.done
        data: {"type":"response.output_text.done","sequence_number":6,"item_id":"msg_1","output_index":0,"content_index":0,"text":"Four.","logprobs":[]}

        event: response.content_part.done
        data: {"type":"response.content_part.done","sequence_number":7,"item_id":"msg_1","output_index":0,"content_index":0,"part":{"type":"output_text","text":"Four.","annotations":[],"logprobs":[]}}

        event: response.output_item.done
        data: {"type":"response.output_item.done","sequence_number":8,"output_index":0,"item":{"type":"message","id":"msg_1","role":"assistant","status":"completed","content":[{"type":"output_text","text":"Four.","annotations":[],"logprobs":[]}],"phase":"final_answer"}}

        event: response.completed
        data: {"type":"response.completed","sequence_number":9,"response":{"id":"resp_1","object":"response","status":"completed","error":null,"incomplete_details":null,"model":"gpt-6.1-terra","output":[{"type":"message","id":"msg_1","role":"assistant","status":"completed","content":[{"type":"output_text","text":"Four.","annotations":[],"logprobs":[]}],"phase":"final_answer"}],"usage":{"input_tokens":8537,"input_tokens_details":{"cached_tokens":8534,"cache_write_tokens":0,"cache_write_tokens_details":{"ttl_30m_tokens":0,"ttl_12h_tokens":0}},"output_tokens":6,"output_tokens_details":{"reasoning_tokens":0},"total_tokens":8543},"store":false,"max_output_tokens":400,"instructions":"cut","tools":[]}}


        """#

    static let tool = #"""
        event: response.created
        data: {"type":"response.created","sequence_number":0,"response":{"id":"resp_1","object":"response","status":"in_progress","error":null,"incomplete_details":null,"model":"gpt-6.1-terra","output":[],"usage":null,"store":false,"max_output_tokens":400,"instructions":"cut","tools":[]}}

        event: response.in_progress
        data: {"type":"response.in_progress","sequence_number":1,"response":{"id":"resp_1","object":"response","status":"in_progress","error":null,"incomplete_details":null,"model":"gpt-6.1-terra","output":[],"usage":null,"store":false,"max_output_tokens":400,"instructions":"cut","tools":[]}}

        event: response.output_item.added
        data: {"type":"response.output_item.added","sequence_number":2,"output_index":0,"item":{"type":"function_call","id":"fc_1","call_id":"call_1","name":"voice_status","arguments":"","status":"in_progress"}}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":3,"item_id":"fc_1","output_index":0,"delta":"{}","obfuscation":"x"}

        event: response.function_call_arguments.done
        data: {"type":"response.function_call_arguments.done","sequence_number":4,"item_id":"fc_1","output_index":0,"arguments":"{}"}

        event: response.output_item.done
        data: {"type":"response.output_item.done","sequence_number":5,"output_index":0,"item":{"type":"function_call","id":"fc_1","call_id":"call_1","name":"voice_status","arguments":"{}","status":"completed"}}

        event: response.completed
        data: {"type":"response.completed","sequence_number":6,"response":{"id":"resp_1","object":"response","status":"completed","error":null,"incomplete_details":null,"model":"gpt-6.1-terra","output":[{"type":"function_call","id":"fc_1","call_id":"call_1","name":"voice_status","arguments":"{}","status":"completed"}],"usage":{"input_tokens":8538,"input_tokens_details":{"cached_tokens":8535,"cache_write_tokens":0,"cache_write_tokens_details":{"ttl_30m_tokens":0,"ttl_12h_tokens":0}},"output_tokens":14,"output_tokens_details":{"reasoning_tokens":0},"total_tokens":8552},"store":false,"max_output_tokens":400,"instructions":"cut","tools":[]}}


        """#

    static let twoTools = #"""
        event: response.created
        data: {"type":"response.created","sequence_number":0,"response":{"id":"resp_1","object":"response","status":"in_progress","error":null,"incomplete_details":null,"model":"gpt-6.1-terra","output":[],"usage":null,"store":false,"max_output_tokens":400,"instructions":"cut","tools":[]}}

        event: response.in_progress
        data: {"type":"response.in_progress","sequence_number":1,"response":{"id":"resp_1","object":"response","status":"in_progress","error":null,"incomplete_details":null,"model":"gpt-6.1-terra","output":[],"usage":null,"store":false,"max_output_tokens":400,"instructions":"cut","tools":[]}}

        event: response.output_item.added
        data: {"type":"response.output_item.added","sequence_number":2,"output_index":0,"item":{"type":"function_call","id":"fc_1","call_id":"call_1","name":"view_zoom","arguments":"","status":"in_progress"}}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":3,"item_id":"fc_1","output_index":0,"delta":"{\"mode\": \"in\"}","obfuscation":"x"}

        event: response.function_call_arguments.done
        data: {"type":"response.function_call_arguments.done","sequence_number":4,"item_id":"fc_1","output_index":0,"arguments":"{\"mode\": \"in\"}"}

        event: response.output_item.done
        data: {"type":"response.output_item.done","sequence_number":5,"output_index":0,"item":{"type":"function_call","id":"fc_1","call_id":"call_1","name":"view_zoom","arguments":"{\"mode\": \"in\"}","status":"completed"}}

        event: response.output_item.added
        data: {"type":"response.output_item.added","sequence_number":6,"output_index":1,"item":{"type":"function_call","id":"fc_2","call_id":"call_2","name":"voice_status","arguments":"","status":"in_progress"}}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":7,"item_id":"fc_2","output_index":1,"delta":"{}","obfuscation":"x"}

        event: response.function_call_arguments.done
        data: {"type":"response.function_call_arguments.done","sequence_number":8,"item_id":"fc_2","output_index":1,"arguments":"{}"}

        event: response.output_item.done
        data: {"type":"response.output_item.done","sequence_number":9,"output_index":1,"item":{"type":"function_call","id":"fc_2","call_id":"call_2","name":"voice_status","arguments":"{}","status":"completed"}}

        event: response.completed
        data: {"type":"response.completed","sequence_number":10,"response":{"id":"resp_1","object":"response","status":"completed","error":null,"incomplete_details":null,"model":"gpt-6.1-terra","output":[{"type":"function_call","id":"fc_1","call_id":"call_1","name":"view_zoom","arguments":"{\"mode\": \"in\"}","status":"completed"},{"type":"function_call","id":"fc_2","call_id":"call_2","name":"voice_status","arguments":"{}","status":"completed"}],"usage":{"input_tokens":8441,"input_tokens_details":{"cached_tokens":0,"cache_write_tokens":8438,"cache_write_tokens_details":{"ttl_30m_tokens":8438,"ttl_12h_tokens":0}},"output_tokens":46,"output_tokens_details":{"reasoning_tokens":0},"total_tokens":8487},"store":false,"max_output_tokens":400,"instructions":"cut","tools":[]}}


        """#

    static let view = #"""
        event: response.created
        data: {"type":"response.created","sequence_number":0,"response":{"id":"resp_1","object":"response","status":"in_progress","error":null,"incomplete_details":null,"model":"gpt-6.1-terra","output":[],"usage":null,"store":false,"max_output_tokens":4000,"instructions":"cut","tools":[]}}

        event: response.in_progress
        data: {"type":"response.in_progress","sequence_number":1,"response":{"id":"resp_1","object":"response","status":"in_progress","error":null,"incomplete_details":null,"model":"gpt-6.1-terra","output":[],"usage":null,"store":false,"max_output_tokens":4000,"instructions":"cut","tools":[]}}

        event: response.output_item.added
        data: {"type":"response.output_item.added","sequence_number":2,"output_index":0,"item":{"type":"function_call","id":"fc_1","call_id":"call_1","name":"show_view","arguments":"","status":"in_progress"}}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":3,"item_id":"fc_1","output_index":0,"delta":"{\"","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":4,"item_id":"fc_1","output_index":0,"delta":"title","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":5,"item_id":"fc_1","output_index":0,"delta":"\":\"","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":6,"item_id":"fc_1","output_index":0,"delta":"Months","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":7,"item_id":"fc_1","output_index":0,"delta":",","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":8,"item_id":"fc_1","output_index":0,"delta":" Days","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":9,"item_id":"fc_1","output_index":0,"delta":" and","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":10,"item_id":"fc_1","output_index":0,"delta":" Seasons","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":11,"item_id":"fc_1","output_index":0,"delta":"\",\"","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":12,"item_id":"fc_1","output_index":0,"delta":"root","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":13,"item_id":"fc_1","output_index":0,"delta":"\":\"","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":14,"item_id":"fc_1","output_index":0,"delta":"card","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":15,"item_id":"fc_1","output_index":0,"delta":"\",\"","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":16,"item_id":"fc_1","output_index":0,"delta":"elements\":{\"card\":{\"type\":\"Card\",\"props\":{\"title\":\"Months, Days","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":31,"item_id":"fc_1","output_index":0,"delta":" and Seasons\",\"description\":\"Northern Hemisphere meteorological","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":40,"item_id":"fc_1","output_index":0,"delta":" seasons; February has 29 days in leap years.\"},\"children\":[\"","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":54,"item_id":"fc_1","output_index":0,"delta":"table\"]},\"table\":{\"type\":\"Table\",\"props\":{\"columns\":[\"Month\",\"","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":69,"item_id":"fc_1","output_index":0,"delta":"Days\",\"Season\"],\"rows\":[[\"January\",\"31\",\"Winter\"],[\"February","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":85,"item_id":"fc_1","output_index":0,"delta":"\",\"28 (29 in leap years)\",\"Winter\"],[\"March\",\"31\",\"Spring\"],","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":103,"item_id":"fc_1","output_index":0,"delta":"[\"April\",\"30\",\"Spring\"],[\"May\",\"31\",\"Spring\"],[\"June\",\"30\",\"","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":122,"item_id":"fc_1","output_index":0,"delta":"Summer\"],[\"July\",\"31\",\"Summer\"],[\"August\",\"31\",\"Summer\"],[\"September","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":140,"item_id":"fc_1","output_index":0,"delta":"\",\"30\",\"Autumn\"],[\"October\",\"31\",\"Autumn\"],[\"November\",\"30\",\"","obfuscation":"x"}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","sequence_number":159,"item_id":"fc_1","output_index":0,"delta":"Autumn\"],[\"December\",\"31\",\"Winter\"]]}}}}","obfuscation":"x"}

        event: response.function_call_arguments.done
        data: {"type":"response.function_call_arguments.done","sequence_number":171,"item_id":"fc_1","output_index":0,"arguments":"{\"title\":\"Months, Days and Seasons\",\"root\":\"card\",\"elements\":{\"card\":{\"type\":\"Card\",\"props\":{\"title\":\"Months, Days and Seasons\",\"description\":\"Northern Hemisphere meteorological seasons; February has 29 days in leap years.\"},\"children\":[\"table\"]},\"table\":{\"type\":\"Table\",\"props\":{\"columns\":[\"Month\",\"Days\",\"Season\"],\"rows\":[[\"January\",\"31\",\"Winter\"],[\"February\",\"28 (29 in leap years)\",\"Winter\"],[\"March\",\"31\",\"Spring\"],[\"April\",\"30\",\"Spring\"],[\"May\",\"31\",\"Spring\"],[\"June\",\"30\",\"Summer\"],[\"July\",\"31\",\"Summer\"],[\"August\",\"31\",\"Summer\"],[\"September\",\"30\",\"Autumn\"],[\"October\",\"31\",\"Autumn\"],[\"November\",\"30\",\"Autumn\"],[\"December\",\"31\",\"Winter\"]]}}}}"}

        event: response.output_item.done
        data: {"type":"response.output_item.done","sequence_number":172,"output_index":0,"item":{"type":"function_call","id":"fc_1","call_id":"call_1","name":"show_view","arguments":"{\"title\":\"Months, Days and Seasons\",\"root\":\"card\",\"elements\":{\"card\":{\"type\":\"Card\",\"props\":{\"title\":\"Months, Days and Seasons\",\"description\":\"Northern Hemisphere meteorological seasons; February has 29 days in leap years.\"},\"children\":[\"table\"]},\"table\":{\"type\":\"Table\",\"props\":{\"columns\":[\"Month\",\"Days\",\"Season\"],\"rows\":[[\"January\",\"31\",\"Winter\"],[\"February\",\"28 (29 in leap years)\",\"Winter\"],[\"March\",\"31\",\"Spring\"],[\"April\",\"30\",\"Spring\"],[\"May\",\"31\",\"Spring\"],[\"June\",\"30\",\"Summer\"],[\"July\",\"31\",\"Summer\"],[\"August\",\"31\",\"Summer\"],[\"September\",\"30\",\"Autumn\"],[\"October\",\"31\",\"Autumn\"],[\"November\",\"30\",\"Autumn\"],[\"December\",\"31\",\"Winter\"]]}}}}","status":"completed"}}

        event: response.completed
        data: {"type":"response.completed","sequence_number":173,"response":{"id":"resp_1","object":"response","status":"completed","error":null,"incomplete_details":null,"model":"gpt-6.1-terra","output":[{"type":"function_call","id":"fc_1","call_id":"call_1","name":"show_view","arguments":"{\"title\":\"Months, Days and Seasons\",\"root\":\"card\",\"elements\":{\"card\":{\"type\":\"Card\",\"props\":{\"title\":\"Months, Days and Seasons\",\"description\":\"Northern Hemisphere meteorological seasons; February has 29 days in leap years.\"},\"children\":[\"table\"]},\"table\":{\"type\":\"Table\",\"props\":{\"columns\":[\"Month\",\"Days\",\"Season\"],\"rows\":[[\"January\",\"31\",\"Winter\"],[\"February\",\"28 (29 in leap years)\",\"Winter\"],[\"March\",\"31\",\"Spring\"],[\"April\",\"30\",\"Spring\"],[\"May\",\"31\",\"Spring\"],[\"June\",\"30\",\"Summer\"],[\"July\",\"31\",\"Summer\"],[\"August\",\"31\",\"Summer\"],[\"September\",\"30\",\"Autumn\"],[\"October\",\"31\",\"Autumn\"],[\"November\",\"30\",\"Autumn\"],[\"December\",\"31\",\"Winter\"]]}}}}","status":"completed"}],"usage":{"input_tokens":8445,"input_tokens_details":{"cached_tokens":8442,"cache_write_tokens":0,"cache_write_tokens_details":{"ttl_30m_tokens":0,"ttl_12h_tokens":0}},"output_tokens":181,"output_tokens_details":{"reasoning_tokens":0},"total_tokens":8626},"store":false,"max_output_tokens":4000,"instructions":"cut","tools":[]}}


        """#

    static let badModel = #"""
        {
          "error": {
            "message": "The model `gpt-no-such-model` does not exist or you do not have access to it.",
            "type": "invalid_request_error",
            "param": null,
            "code": "model_not_found"
          }
        }
        """#

    static let badKey = #"""
        {
          "error": {
            "message": "Incorrect API key provided: <key>. You can find your API key at https://platform.openai.com/account/api-keys.",
            "type": "invalid_request_error",
            "code": "invalid_api_key",
            "param": null
          },
          "status": 401
        }
        """#
}
