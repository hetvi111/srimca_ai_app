import os
from .fallback import get_fallback_answer
from .retriever import retrieve_context

_openai_client = None


def get_client():
    """Create the OpenAI client only when an API key is configured."""
    global _openai_client
    api_key = os.getenv("OPENAI_API_KEY")
    if not api_key:
        return None

    if _openai_client is None:
        try:
            from openai import OpenAI
            _openai_client = OpenAI(api_key=api_key)
        except Exception as error:
            print(f"OpenAI init error: {error}")
            return None

    return _openai_client


def get_gpt_answer(question, context=None):
    """
    Generate an SRIMCA-grounded answer.

    `context` is optional to preserve compatibility with existing calls.
    If the caller does not supply it, this function retrieves it here.
    """
    question = (question or "").strip()
    if not question:
        return "Please enter a question about SRIMCA."

    if context is None:
        context = retrieve_context(question, top_k=8)

    client = get_client()
    if client:
        try:
            system_instruction = (
                "You are SRIMCA AI Assistant, the official information assistant "
                "for Shrimad Rajchandra Institute of Management and Computer "
                "Application (SRIMCA).\n"
                "Answer using ONLY the SRIMCA CONTEXT supplied by the user message. "
                "Do not use outside knowledge or invent missing facts.\n"
                "Answer only the latest question. Never repeat previous questions, "
                "retrieval instructions, search labels, or internal system text.\n"
                "For faculty-subject questions, list EVERY subject explicitly "
                "assigned to the named faculty member in the supplied context. "
                "Group the subjects by programme and semester, and include "
                "division when the context specifies it. Do not include another "
                "faculty member's subjects. Distinguish subject teachers from "
                "practical-session assistants and Training & Placement entries.\n"
                "If the context explicitly identifies a faculty member but gives "
                "no subject for that person, say the available records do not "
                "specify their subject. If no relevant information is present, "
                "say that the information is not available in the SRIMCA records.\n"
                "Keep the answer clear, concise, and easy for students to read.\n"
                "Detect the user's language and answer in the same language "
                "(English, Gujarati, or Hindi)."
            )

            user_content = (
                f"SRIMCA CONTEXT:\n"
                f"{context if context else '[No relevant SRIMCA context was retrieved.]'}"
                f"\n\nLATEST USER QUESTION:\n{question}"
            )

            response = client.chat.completions.create(
                model="gpt-4o-mini",
                messages=[
                    {"role": "system", "content": system_instruction},
                    {"role": "user", "content": user_content},
                ],
                timeout=20,
                temperature=0.1,
                max_tokens=500,
            )

            answer = response.choices[0].message.content
            if answer and answer.strip():
                return answer.strip()

        except Exception as error:
            print(f"OpenAI Error: {error}")

    # Keep the existing offline/local fallback path.
    try:
        answer = get_fallback_answer(question)
        if answer and answer.strip():
            return answer.strip()
    except Exception as error:
        print(f"Fallback Error: {error}")

    return (
        "SRIMCA AI is currently unable to find a reliable answer. "
        "Please try rephrasing your question."
    )
