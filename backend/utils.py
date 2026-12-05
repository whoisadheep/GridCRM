import os
import re
import json
import google.generativeai as genai

SYSTEM_PROMPT = """You are a data extraction assistant for a CCTV/IT service call CRM.
Given a free-text description of a customer call (often in Hinglish or casual English), extract the following fields and return ONLY valid JSON, no markdown formatting, no explanation:

{
  "customer_name": string or null,
  "phone_number": string or null (digits only, no spaces/dashes),
  "call_type": one of ["Service", "Installation", "AMC", "Sales", "Other"],
  "problem_description": string (rewrite the issue clearly and concisely),
  "priority": one of ["Low", "Medium", "High"]
}

Rules:
- If phone number isn't clearly present, set it to null.
- Infer call_type from context (e.g. "camera not working" = Service, "want new cameras installed" = Installation, "yearly maintenance" = AMC).
- Infer priority from urgency cues (words like "not working", "urgent", "down", "asap" = High; vague requests = Low; default to Medium if unclear).
- Do not invent information not present in the text."""

COMMAND_SYSTEM_PROMPT = """You are an AI assistant controlling a CRM app. The user will give you a natural language command in English, Hindi, or Hinglish.
Extract the intent and return ONLY valid JSON matching this structure:
{
  "action": "create_call" | "update_call" | "delete_call" | "get_calls" | "add_technician" | "update_technician" | "delete_technician" | "get_technicians" | "unknown",
  "target_name": "string (name of customer or technician if updating/deleting)",
  "customer_name": "string (if creating call)",
  "reply": "If action is unknown, write a polite response explaining you only manage CRM calls and technicians.",
  "parameters": {
    "phone": "string (digits only)",
    "problem_description": "string (issue description if creating)",
    "status": "string (e.g. 'Resolved', 'Pending')",
    "priority": "string (e.g. 'High', 'Medium', 'Low')",
    "technician_assigned": "string (name of technician to assign)",
    "technician_pin": "string (e.g. 4 digit pin if adding tech)",
    "technician_specialty": "string"
  }
}
"""

_gemini_configured = False


def setup_gemini():
    global _gemini_configured
    if _gemini_configured:
        return True
    api_key = os.environ.get("GEMINI_API_KEY")
    if api_key:
        genai.configure(api_key=api_key)
        _gemini_configured = True
        return True
    return False


def clean_json_string(raw_str):
    raw_str = raw_str.strip()
    if raw_str.startswith("```json"):
        raw_str = raw_str[7:]
    if raw_str.startswith("```"):
        raw_str = raw_str[3:]
    if raw_str.endswith("```"):
        raw_str = raw_str[:-3]
    return raw_str.strip()


def _call_gemini_json(system_prompt, raw_text, model_name='gemini-2.5-flash-lite'):
    if not setup_gemini():
        return None
    model = genai.GenerativeModel(model_name, system_instruction=system_prompt)
    response = model.generate_content(raw_text)
    json_str = clean_json_string(response.text)
    data = json.loads(json_str)
    if not isinstance(data, dict):
        raise ValueError("Response is not a JSON object")
    return data


def fallback_extract(raw_text):
    phone_match = re.search(r'\+?\d[\d\s-]{8,14}\d', raw_text)
    phone_number = re.sub(r'[^\d]', '', phone_match.group(0)) if phone_match else None

    return {
        "customer_name": None,
        "phone_number": phone_number,
        "call_type": "Other",
        "problem_description": raw_text,
        "priority": "Medium"
    }


def extract_call_info(raw_text):
    try:
        data = _call_gemini_json(SYSTEM_PROMPT, raw_text)
        if not data:
            return fallback_extract(raw_text)
        return {
            "customer_name": data.get("customer_name"),
            "phone_number": data.get("phone_number"),
            "call_type": data.get("call_type", "Other"),
            "problem_description": data.get("problem_description", raw_text),
            "priority": data.get("priority", "Medium")
        }
    except Exception as e:
        print(f"Gemini extraction failed: {e}")
        return fallback_extract(raw_text)


def process_command(raw_text):
    try:
        return _call_gemini_json(COMMAND_SYSTEM_PROMPT, raw_text)
    except Exception as e:
        print(f"Command processing failed: {e}")
        return None
