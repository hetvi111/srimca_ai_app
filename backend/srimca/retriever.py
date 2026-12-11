import math
import re
from .config import get_knowledge_collection, get_embedding_model


def cosine_similarity(vec1, vec2, eps: float = 1e-12) -> float:
    """Calculate cosine similarity between two vectors."""
    if vec1 is None or vec2 is None or len(vec1) != len(vec2):
        return 0.0

    dot = sum(float(a) * float(b) for a, b in zip(vec1, vec2))
    norm1 = math.sqrt(sum(float(a) * float(a) for a in vec1))
    norm2 = math.sqrt(sum(float(b) * float(b) for b in vec2))

    if norm1 <= eps or norm2 <= eps:
        return 0.0

    return dot / (norm1 * norm2)


def _ensure_list(value):
    """Convert an embedding-like object to a plain Python list."""
    if value is None:
        return None
    if hasattr(value, "tolist"):
        return value.tolist()
    try:
        return list(value)
    except Exception:
        return None


def _normalize(value: str) -> str:
    """Normalize text for case-insensitive exact-name matching."""
    return re.sub(r"[^a-z0-9]+", " ", (value or "").lower()).strip()


def _extract_faculty_name(question: str):
    """Extract a faculty name from common faculty-subject question formats."""
    q = (question or "").strip().rstrip("?.! ")

    patterns = [
        r"(?:which|what)\s+subjects?\s+(?:does|do)\s+(.+?)\s+teach(?:es)?$",
        r"(.+?)\s+which\s+subjects?\s+teach(?:es)?$",
        r"(?:which|what)\s+subjects?\s+(?:are\s+)?taught\s+by\s+(.+)$",
        r"(?:which|what)\s+subject\s+is\s+taught\s+by\s+(.+)$",
        r"(.+?)\s+teach(?:es)?\s+(?:which|what)\s+subjects?$",
    ]

    for pattern in patterns:
        match = re.search(pattern, q, flags=re.IGNORECASE)
        if match:
            name = match.group(1).strip(" ,:;")
            # Remove common conversational prefixes without altering the name.
            name = re.sub(r"^(please\s+tell\s+me\s+|tell\s+me\s+)", "", name, flags=re.I)
            if len(name.split()) >= 2:
                return name
    return None


def _load_documents_and_embeddings(collection):
    """Read documents and embeddings from supported collection interfaces."""
    documents, embeddings = [], []

    if hasattr(collection, "get"):
        try:
            results = collection.get(include=["documents", "embeddings"])
            documents = results.get("documents") or []
            embeddings = results.get("embeddings") or []
        except Exception:
            documents, embeddings = [], []

    # MongoDB-style fallback.
    if not documents or not embeddings:
        documents, embeddings = [], []
        try:
            cursor = collection.find({}, {"_id": 0, "text": 1, "embedding": 1})
            for item in cursor:
                text = item.get("text", "")
                embedding = _ensure_list(item.get("embedding"))
                if text and embedding:
                    documents.append(text)
                    embeddings.append(embedding)
        except Exception:
            # Iterable fallback for simple collection wrappers.
            try:
                for item in collection:
                    if not isinstance(item, dict):
                        continue
                    text = item.get("text", "")
                    embedding = _ensure_list(item.get("embedding"))
                    if text and embedding:
                        documents.append(text)
                        embeddings.append(embedding)
            except Exception:
                pass

    cleaned = []
    for document, embedding in zip(documents, embeddings):
        embedding = _ensure_list(embedding)
        if isinstance(document, str) and document.strip() and embedding:
            cleaned.append((document.strip(), embedding))
    return cleaned


def retrieve_context(question, top_k: int = 6):
    """
    Retrieve relevant SRIMCA knowledge.

    For faculty-subject questions, first return every stored document that
    explicitly contains the requested faculty name. This avoids returning
    only one semantically similar subject and omitting the faculty member's
    other semester assignments. Other questions use embedding similarity.
    """
    try:
        if not question or not question.strip():
            return ""

        embedding_model = get_embedding_model()
        collection = get_knowledge_collection()
        if embedding_model is None or collection is None:
            return ""

        documents = _load_documents_and_embeddings(collection)
        if not documents:
            return ""

        # Faculty questions need complete matching records, not just top-1.
        faculty_name = _extract_faculty_name(question)
        if faculty_name:
            normalized_name = _normalize(faculty_name)
            exact_matches = [
                document
                for document, _ in documents
                if normalized_name and normalized_name in _normalize(document)
            ]
            if exact_matches:
                # Preserve source order and remove duplicate chunks.
                unique_matches = list(dict.fromkeys(exact_matches))
                return "\n\n".join(unique_matches)

        # Semantic retrieval for general SRIMCA questions.
        question_embedding = _ensure_list(embedding_model.encode(question))
        if not question_embedding:
            return ""

        scored = []
        for document, embedding in documents:
            score = cosine_similarity(question_embedding, embedding)
            scored.append((score, document))

        scored.sort(key=lambda item: item[0], reverse=True)
        limit = max(1, min(int(top_k or 6), 12))
        selected = [document for _, document in scored[:limit]]
        return "\n\n".join(dict.fromkeys(selected))

    except Exception as error:
        print(f"Retriever Error: {error}")
        return ""
