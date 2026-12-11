"""
seed_sem3_students.py

Add / update 30 Semester 3 student accounts in the SRIMCA AI MongoDB database.

Enrollment numbers:
    202504104610001 through 202504104610030

Initial password rule requested:
    "mca" + last three digits of the enrollment number
    Example: ...001 -> mca001, ...006 -> mca006, ...030 -> mca030

Compatibility features:
1. Uses bcrypt.hashpw() matching backend/auth.py verification (NOT werkzeug scrypt).
2. Sets all required SRIMCA AI student fields:
   - email: {enrollment}@srimca.edu
   - enrollment, enrollment_no, enrollment_number, username
   - department: mca, course: mca
   - semester: '3'
   - profile dict with nested semester and department
   - is_active: True, email_verified: True
3. Configures custom DNS nameservers to prevent Windows DNS SRV lookup timeouts.
4. Auto-repairs previous incomplete entries (e.g. missing email/name or invalid scrypt hashes)
   and promotes existing accounts with these enrollment numbers to Semester 3.
"""

import os
import sys
from datetime import datetime, timezone

# Fix DNS resolution on Windows environments for mongodb+srv
try:
    import dns.resolver
    dns.resolver.default_resolver = dns.resolver.Resolver(configure=False)
    dns.resolver.default_resolver.nameservers = ['8.8.8.8', '1.1.1.1']
except Exception as dns_err:
    print(f"DNS resolver setup notice: {dns_err}")

import bcrypt
from pymongo import MongoClient
from pymongo.errors import PyMongoError

MONGODB_URI = os.getenv("MONGODB_URI", "mongodb+srv://n8n:n8nconnection@cluster0.guplsjx.mongodb.net")
DATABASE_NAME = os.getenv("MONGODB_DATABASE", "srimca_ai")
COLLECTION_NAME = os.getenv("MONGODB_USERS_COLLECTION", "users")

START_ENROLLMENT = 202504104610001
END_ENROLLMENT = 202504104610030


def make_student_document(enrollment_no: str) -> dict:
    """Generate complete student document adhering to SRIMCA AI UserModel schema."""
    # Password rule: "mca" followed by the last three digits of the enrollment number (e.g. mca001, mca006)
    initial_password = f"mca{enrollment_no[-3:]}"
    hashed_password = bcrypt.hashpw(initial_password.encode("utf-8"), bcrypt.gensalt()).decode("utf-8")

    now = datetime.now(timezone.utc)
    email = f"{enrollment_no}@srimca.edu"
    name = f"MCA Student {enrollment_no[-3:]}"

    return {
        "name": name,
        "email": email,
        "password": hashed_password,
        "role": "student",
        "semester": "3",
        "department": "mca",
        "course": "mca",
        "enrollment": enrollment_no,
        "enrollment_no": enrollment_no,
        "enrollment_number": enrollment_no,
        "username": enrollment_no,
        "mobile": "",
        "address": "",
        "dob": "",
        "is_active": True,
        "email_verified": True,
        "profile": {
            "phone": "",
            "address": "",
            "semester": "3",
            "department": "mca",
            "course": "mca",
            "enrollment_number": enrollment_no,
        },
        "created_at": now,
        "updated_at": now,
    }


def main() -> None:
    print(f"Connecting to MongoDB at {DATABASE_NAME}...")
    client = MongoClient(MONGODB_URI, serverSelectionTimeoutMS=15000, tls=True)

    try:
        client.admin.command("ping")
        print("Connected to MongoDB successfully.")
        collection = client[DATABASE_NAME][COLLECTION_NAME]

        inserted = 0
        updated = 0

        for number in range(START_ENROLLMENT, END_ENROLLMENT + 1):
            enrollment_no = str(number)
            initial_password = f"mca{enrollment_no[-3:]}"
            hashed_password = bcrypt.hashpw(initial_password.encode("utf-8"), bcrypt.gensalt()).decode("utf-8")

            existing = collection.find_one({
                "$or": [
                    {"enrollment": enrollment_no},
                    {"enrollment_no": enrollment_no},
                    {"enrollment_number": enrollment_no},
                    {"username": enrollment_no},
                    {"email": f"{enrollment_no}@srimca.edu"},
                ]
            })

            if existing:
                # Update existing account to Semester 3 and set password to mca(last three digits)
                update_fields = {
                    "password": hashed_password,
                    "semester": "3",
                    "department": "mca",
                    "course": "mca",
                    "enrollment": enrollment_no,
                    "enrollment_number": enrollment_no,
                    "enrollment_no": enrollment_no,
                    "profile.semester": "3",
                    "profile.department": "mca",
                    "profile.course": "mca",
                    "profile.enrollment_number": enrollment_no,
                    "updated_at": datetime.now(timezone.utc),
                }

                if not existing.get("email"):
                    update_fields["email"] = f"{enrollment_no}@srimca.edu"
                if not existing.get("name"):
                    update_fields["name"] = f"MCA Student {enrollment_no[-3:]}"
                if not existing.get("username"):
                    update_fields["username"] = enrollment_no
                if "is_active" not in existing:
                    update_fields["is_active"] = True
                if "email_verified" not in existing:
                    update_fields["email_verified"] = True

                collection.update_one({"_id": existing["_id"]}, {"$set": update_fields})
                print(f"UPDATED: {enrollment_no} | email: {existing.get('email', update_fields.get('email'))} | password: {initial_password}")
                updated += 1
                continue

            # Insert new student record
            document = make_student_document(enrollment_no)
            collection.insert_one(document)
            print(f"ADDED: {enrollment_no} | email: {document['email']} | password: {initial_password}")
            inserted += 1

        print("\n===============================")
        print(f"Database: {DATABASE_NAME}")
        print(f"Collection: {COLLECTION_NAME}")
        print(f"Total processed: {END_ENROLLMENT - START_ENROLLMENT + 1}")
        print(f"Newly inserted: {inserted}")
        print(f"Updated accounts: {updated}")
        print("===============================\n")

    except PyMongoError as exc:
        print(f"MongoDB error: {exc}")
        raise
    finally:
        client.close()


if __name__ == "__main__":
    main()
