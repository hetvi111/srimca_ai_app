"""
Firebase Admin SDK Integration
Handles Firebase authentication and token verification
"""

import os
import json
import firebase_admin
from firebase_admin import credentials, auth
from flask import jsonify, request, g
from functools import wraps
from config import get_config

# Firebase admin instance
_firebase_app = None


def _safe_print(msg: str):
    """Print message safely on platforms with restricted output encoding (e.g. Windows cp1252)"""
    try:
        print(msg)
    except UnicodeEncodeError:
        try:
            safe_msg = msg.encode('ascii', 'backslashreplace').decode('ascii')
            print(safe_msg)
        except Exception:
            pass


def initialize_firebase():
    """
    Initialize Firebase Admin SDK
    Uses the service account JSON file directly
    """
    global _firebase_app
    
    # Check if Firebase is already initialized
    if _firebase_app is not None:
        return _firebase_app
    
    try:
        # Check custom credentials path environment variable first
        env_cred_path = os.getenv('FIREBASE_CREDENTIALS_PATH') or os.getenv('GOOGLE_APPLICATION_CREDENTIALS')
        if env_cred_path and os.path.exists(env_cred_path):
            cred = credentials.Certificate(env_cred_path)
            _firebase_app = firebase_admin.initialize_app(cred)
            _safe_print(f"Firebase Admin SDK initialized from env credentials path: {env_cred_path}")
            return _firebase_app

        # Check raw JSON string in environment variable (for Vercel / serverless deployments)
        raw_json = os.getenv('FIREBASE_SERVICE_ACCOUNT_JSON') or os.getenv('FIREBASE_CONFIG_JSON')
        if raw_json:
            try:
                cred_dict = json.loads(raw_json)
                cred = credentials.Certificate(cred_dict)
                _firebase_app = firebase_admin.initialize_app(cred)
                _safe_print("✅ Firebase Admin SDK initialized from FIREBASE_SERVICE_ACCOUNT_JSON env var")
                return _firebase_app
            except Exception as e:
                _safe_print(f"⚠️ Error parsing FIREBASE_SERVICE_ACCOUNT_JSON: {e}")

        # Try to load from default JSON file
        json_path = os.path.join(os.path.dirname(__file__), 'srimcaai-firebase-adminsdk-fbsvc-e50090f727.json')
        if not os.path.exists(json_path):
            # Check for any adminsdk json in backend folder
            backend_dir = os.path.dirname(__file__)
            for f in os.listdir(backend_dir):
                if 'firebase-adminsdk' in f.lower() and f.endswith('.json'):
                    json_path = os.path.join(backend_dir, f)
                    break
        
        if os.path.exists(json_path):
            cred = credentials.Certificate(json_path)
            _firebase_app = firebase_admin.initialize_app(cred)
            _safe_print(f" Firebase Admin SDK initialized from JSON file: {os.path.basename(json_path)}")
            return _firebase_app
        else:
            # Fall back to environment variables
            config = get_config()
            if not config.FIREBASE_PRIVATE_KEY or not config.FIREBASE_CLIENT_EMAIL:
                _safe_print(" Firebase credentials not found. Firebase auth will be disabled.")
                return None
            
            # Handle newlines in private key
            private_key = config.FIREBASE_PRIVATE_KEY
            if '\\n' in private_key:
                private_key = private_key.replace('\\n', '\n')
            
            cred_dict = {
                "type": "service_account",
                "project_id": config.FIREBASE_PROJECT_ID,
                "private_key": private_key,
                "client_email": config.FIREBASE_CLIENT_EMAIL,
                "token_uri": "https://oauth2.googleapis.com/token",
            }
            
            cred = credentials.Certificate(cred_dict)
            _firebase_app = firebase_admin.initialize_app(cred)
            _safe_print(f"✅ Firebase Admin SDK initialized for project: {config.FIREBASE_PROJECT_ID}")
            return _firebase_app
        
    except Exception as e:
        _safe_print(f"❌ Failed to initialize Firebase: {e}")
        return None


def get_firebase_app():
    """Get the Firebase app instance"""
    global _firebase_app
    
    if _firebase_app is None:
        initialize_firebase()
    
    return _firebase_app


def verify_firebase_token(id_token: str):
    """
    Verify a Firebase ID token
    Returns the decoded token if valid, None otherwise
    """
    try:
        app = get_firebase_app()
        if app is None:
            return None
        
        decoded_token = auth.verify_id_token(id_token, app=app)
        return decoded_token
    
    except auth.InvalidIdTokenError:
        print("Invalid Firebase ID token")
        return None
    except auth.ExpiredIdTokenError:
        print("Expired Firebase ID token")
        return None
    except Exception as e:
        print(f"Firebase token verification error: {e}")
        return None


def get_firebase_user(uid: str):
    """
    Get Firebase user by UID
    Returns user record if found, None otherwise
    """
    try:
        app = get_firebase_app()
        if app is None:
            return None
        
        user = auth.get_user(uid, app=app)
        return user
    
    except auth.UserNotFoundError:
        return None
    except Exception as e:
        print(f"Error getting Firebase user: {e}")
        return None


def create_custom_token(uid: str, additional_claims: dict = None):
    """
    Create a custom Firebase token
    Can be used for custom authentication flow
    """
    try:
        app = get_firebase_app()
        if app is None:
            return None
        
        custom_token = auth.create_custom_token(uid, developer_claims=additional_claims, app=app)
        if isinstance(custom_token, bytes):
            return custom_token.decode('utf-8')
        return custom_token
    
    except Exception as e:
        print(f"Error creating custom token: {e}")
        return None


def require_firebase_auth(f):
    """
    Decorator to require Firebase authentication for Flask routes
    """
    @wraps(f)
    def decorated_function(*args, **kwargs):
        # Get the ID token from the request header
        auth_header = request.headers.get('Authorization')
        
        if not auth_header:
            return jsonify({'error': 'No authorization header provided'}), 401
        
        # Check if it's a Bearer token
        parts = auth_header.split()
        if len(parts) != 2 or parts[0].lower() != 'bearer':
            return jsonify({'error': 'Invalid authorization header format'}), 401
        
        id_token = parts[1]
        
        # Verify the token
        decoded_token = verify_firebase_token(id_token)
        
        if decoded_token is None:
            return jsonify({'error': 'Invalid or expired token'}), 401
        
        # Add the decoded token to Flask g and request context
        g.firebase_user = decoded_token
        g.firebase_uid = decoded_token.get('uid')
        setattr(request, 'firebase_user', decoded_token)
        setattr(request, 'firebase_uid', decoded_token.get('uid'))
        
        return f(*args, **kwargs)
    
    return decorated_function


def optional_firebase_auth(f):
    """
    Decorator for optional Firebase authentication
    If a valid token is provided, it will be available in request.firebase_user / g.firebase_user
    """
    @wraps(f)
    def decorated_function(*args, **kwargs):
        auth_header = request.headers.get('Authorization')
        
        user = None
        uid = None
        
        if auth_header:
            parts = auth_header.split()
            if len(parts) == 2 and parts[0].lower() == 'bearer':
                id_token = parts[1]
                decoded_token = verify_firebase_token(id_token)
                if decoded_token:
                    user = decoded_token
                    uid = decoded_token.get('uid')
        
        g.firebase_user = user
        g.firebase_uid = uid
        setattr(request, 'firebase_user', user)
        setattr(request, 'firebase_uid', uid)
        
        return f(*args, **kwargs)
    
    return decorated_function


def get_user_by_email(email: str):
    """
    Get Firebase user by email
    Returns user record if found, None otherwise
    """
    try:
        app = get_firebase_app()
        if app is None:
            return None
        
        user = auth.get_user_by_email(email, app=app)
        return user
    
    except auth.UserNotFoundError:
        return None
    except Exception as e:
        print(f"Error getting user by email: {e}")
        return None


def is_firebase_enabled():
    """Check if Firebase is properly initialized"""
    return get_firebase_app() is not None


# ================= FCM PUSH NOTIFICATIONS =================

def _get_android_config(priority: str = 'medium', collapse_key: str = None, tag: str = None):
    """Generate Android-specific configuration with priority mapping for Heads-Up and Lock-Screen display"""
    try:
        from firebase_admin import messaging
        # Treat medium/high/urgent/emergency as high priority for heads-up overlay & lock-screen
        priority_map = {
            'emergency': 'high',
            'urgent': 'high',
            'high': 'high',
            'medium': 'high',
            'normal': 'high',
            'low': 'normal'
        }
        fcm_priority = priority_map.get(str(priority).lower(), 'high')
        return messaging.AndroidConfig(
            priority=fcm_priority,
            collapse_key=collapse_key,
            notification=messaging.AndroidNotification(
                channel_id='srimca_heads_up_channel',
                priority='max',
                visibility='public',  # Lock-Screen visibility: public displays full content
                default_sound=True,
                default_vibrate_timings=True,
                default_light_settings=True,
                tag=tag,  # Tag ensures duplicate alerts collapse in Android shade
            )
        )
    except Exception:
        return None


def normalize_sem_code(sem_str: str) -> str:
    """Normalize semester string into 'semX' (e.g. 'Semester 3', 'Sem 3', '3rd', '3' -> 'sem3')"""
    if not sem_str:
        return ''
    s = str(sem_str).strip().lower()
    digits = ''.join(c for c in s if c.isdigit())
    if digits:
        return f"sem{digits}"
    return s.replace(' ', '')


def normalize_course_code(course_str: str) -> str:
    """Normalize course string into clean code (e.g. 'MCA', 'mca' -> 'mca')"""
    if not course_str:
        return ''
    return str(course_str).strip().lower().replace(' ', '_')


def get_target_device_tokens(
    target_role: str = 'all',
    target_courses: list = None,
    target_semesters: list = None
) -> list:
    """
    Retrieve unique FCM device tokens from MongoDB matching target audience.
    Supports targeting by role, course, and semester.
    Admin tokens are always included so administrators oversee official notices.
    """
    try:
        from database import get_collection, Collections
        users_col = get_collection(Collections.USERS)

        target_role = (target_role or 'all').strip().lower()
        target_courses = [str(c).strip() for c in (target_courses or []) if str(c).strip()]
        target_semesters = [str(s).strip() for s in (target_semesters or []) if str(s).strip()]

        normalized_target_sems = {normalize_sem_code(s) for s in target_semesters if normalize_sem_code(s)}

        # Build base query for users having at least one token
        token_exists_condition = {
            '$or': [
                {'fcm_tokens': {'$exists': True, '$ne': [], '$ne': None}},
                {'fcm_token': {'$exists': True, '$ne': '', '$ne': None}}
            ]
        }

        # Role filter
        if target_role == 'all':
            query = token_exists_condition
        elif target_role == 'faculty':
            query = {
                '$and': [
                    token_exists_condition,
                    {'$or': [{'role': 'faculty'}, {'role': 'admin'}]}
                ]
            }
        elif target_role == 'admin':
            query = {
                '$and': [
                    token_exists_condition,
                    {'role': 'admin'}
                ]
            }
        elif target_role == 'student':
            # Role is student (or admin)
            role_condition = {'$or': [{'role': 'student'}, {'role': 'admin'}]}
            query = {'$and': [token_exists_condition, role_condition]}
        else:
            query = token_exists_condition

        user_docs = list(users_col.find(
            query,
            {
                'role': 1,
                'department': 1,
                'course': 1,
                'semester': 1,
                'profile': 1,
                'fcm_token': 1,
                'fcm_tokens': 1
            }
        ))

        target_tokens = set()

        for user in user_docs:
            u_role = (user.get('role') or '').lower()

            # Admins always receive all official notices
            if u_role == 'admin':
                _add_user_tokens(user, target_tokens)
                continue

            # If targeting faculty, role must match
            if target_role == 'faculty':
                if u_role == 'faculty':
                    _add_user_tokens(user, target_tokens)
                continue

            # If target_role is student
            if target_role == 'student':
                if u_role != 'student':
                    continue

                # Check course match if restricted
                profile = user.get('profile', {}) or {}
                user_course = (
                    user.get('department') or
                    user.get('course') or
                    profile.get('course') or
                    profile.get('department') or
                    ''
                ).strip()

                user_sem = (
                    user.get('semester') or
                    profile.get('semester') or
                    ''
                ).strip()

                # Course filter
                if target_courses:
                    course_matched = False
                    user_course_clean = normalize_course_code(user_course)
                    for tc in target_courses:
                        if normalize_course_code(tc) in user_course_clean or user_course_clean in normalize_course_code(tc):
                            course_matched = True
                            break
                    if not course_matched:
                        continue

                # Semester filter
                if target_semesters:
                    user_sem_clean = normalize_sem_code(user_sem)
                    sem_matched = False
                    if user_sem_clean in normalized_target_sems:
                        sem_matched = True
                    else:
                        # Raw substring match
                        for ts in target_semesters:
                            if ts.lower() in user_sem.lower():
                                sem_matched = True
                                break
                    if not sem_matched:
                        continue

                _add_user_tokens(user, target_tokens)
                continue

            # target_role == 'all'
            _add_user_tokens(user, target_tokens)

        return list(target_tokens)
    except Exception as e:
        _safe_print(f"⚠️ Error resolving target device tokens: {e}")
        return []


def _add_user_tokens(user_doc: dict, token_set: set):
    """Helper to extract active tokens from user document"""
    # 1. fcm_tokens array (multi-device support)
    raw_tokens = user_doc.get('fcm_tokens')
    if isinstance(raw_tokens, list):
        for item in raw_tokens:
            if isinstance(item, str) and item.strip():
                token_set.add(item.strip())
            elif isinstance(item, dict) and item.get('token'):
                tok = str(item['token']).strip()
                if tok and not item.get('is_deactivated', False):
                    token_set.add(tok)

    # 2. single fcm_token field (backward compatibility)
    single_tok = user_doc.get('fcm_token')
    if isinstance(single_tok, str) and single_tok.strip():
        token_set.add(single_tok.strip())


def cleanup_invalid_fcm_tokens(dead_tokens: list):
    """Deactivate or remove invalid FCM tokens from MongoDB"""
    if not dead_tokens:
        return
    try:
        from database import get_collection, Collections
        users_col = get_collection(Collections.USERS)

        for token in dead_tokens:
            # Remove from single field and fcm_tokens array
            users_col.update_many(
                {'fcm_token': token},
                {'$unset': {'fcm_token': ''}}
            )
            users_col.update_many(
                {'fcm_tokens': token},
                {'$pull': {'fcm_tokens': token}}
            )
            users_col.update_many(
                {'fcm_tokens.token': token},
                {'$pull': {'fcm_tokens': {'token': token}}}
            )
        _safe_print(f"🧹 Cleaned up {len(dead_tokens)} dead/unregistered FCM token(s) from database.")
    except Exception as e:
        _safe_print(f"⚠️ Failed to clean up dead tokens: {e}")


def send_push_notification(
    title: str,
    body: str,
    target_role: str = 'all',
    target_topics: list = None,
    priority: str = 'medium',
    data: dict = None,
    target_courses: list = None,
    target_semesters: list = None
):
    """
    Send push notification to users based on role, target topics, courses, and semesters.
    Uses Firebase Admin Multicast for direct token delivery with automatic invalid-token cleanup.
    Also broadcasts to targeted topic(s) without unauthorized leak.
    
    Parameters:
    - title: Notification title (or notice title)
    - body: Notification body
    - target_role: 'all', 'student', 'faculty', 'admin'
    - target_topics: Optional explicit topic names
    - priority: 'emergency', 'urgent', 'high', 'normal', 'medium', 'low'
    - data: Optional data payload for in-app navigation
    - target_courses: Targeted student courses (e.g. ['MCA'])
    - target_semesters: Targeted student semesters (e.g. ['Semester 3'])
    """
    app = get_firebase_app()
    if app is None:
        _safe_print("⚠️ Firebase not initialized. Skipping push notification.")
        return False

    try:
        from firebase_admin import messaging

        # Format official SRIMCA AI notification banner
        # Expected format:
        # Header/Title: SRIMCA AI — New College Notice (or category)
        # Body: <Notice Title>\n<Notice Content Preview>
        category = (data or {}).get('category') or (data or {}).get('type') or 'notice'
        cat_labels = {
            'exam': 'Exam Update',
            'event': 'Campus Event',
            'notice': 'New College Notice',
            'announcement': 'Important Announcement'
        }
        category_title = cat_labels.get(category.lower(), 'New College Notice')

        if title.startswith('SRIMCA AI'):
            notification_title = title
            notification_body = body
        else:
            notification_title = f"SRIMCA AI — {category_title}"
            notification_body = f"{title}\n{body}" if body else title

        # Data payload (all keys and values must be strings)
        data_payload = {str(k): str(v) for k, v in (data or {}).items()}
        data_payload['title'] = str(title)
        data_payload['message'] = str(body)
        data_payload['priority'] = str(priority)
        data_payload['channel_id'] = 'srimca_heads_up_channel'
        data_payload['visibility'] = 'public'
        data_payload['click_action'] = 'FLUTTER_NOTIFICATION_CLICK'
        if 'route' not in data_payload:
            data_payload['route'] = 'notice'

        # Collapse duplicate notifications in status bar and Firebase servers
        notif_id_val = data_payload.get('notification_id') or data_payload.get('notice_id') or abs(hash(title))
        notif_tag = f"srimca_{notif_id_val}"
        android_config = _get_android_config(priority=priority, collapse_key=notif_tag, tag=notif_tag)

        # -------------------------------------------------------------
        # 1. DIRECT MULTICAST DELIVERY TO TARGETED DEVICE TOKENS (PRIMARY)
        # -------------------------------------------------------------
        tokens = get_target_device_tokens(
            target_role=target_role,
            target_courses=target_courses,
            target_semesters=target_semesters
        )

        dead_tokens = []
        multicast_success_count = 0

        if tokens:
            # FCM multicast supports batches of up to 500 tokens
            chunk_size = 500
            for i in range(0, len(tokens), chunk_size):
                batch_tokens = tokens[i:i + chunk_size]
                try:
                    multicast_msg = messaging.MulticastMessage(
                        notification=messaging.Notification(
                            title=notification_title,
                            body=notification_body,
                        ),
                        data=data_payload,
                        tokens=batch_tokens,
                        android=android_config,
                    )
                    batch_resp = messaging.send_each_for_multicast(multicast_msg, app=app)
                    multicast_success_count += batch_resp.success_count
                    _safe_print(f"✅ Multicast sent to {batch_resp.success_count}/{len(batch_tokens)} targeted device(s).")

                    # Identify dead/unregistered tokens for automatic database cleanup
                    for idx, resp in enumerate(batch_resp.responses):
                        if not resp.success and resp.exception:
                            err_str = str(resp.exception).lower()
                            if 'not-registered' in err_str or 'invalid-argument' in err_str or 'unregistered' in err_str:
                                dead_tokens.append(batch_tokens[idx])
                except Exception as batch_err:
                    _safe_print(f"⚠️ Error sending multicast batch: {batch_err}")

        # Clean up any dead tokens reported by Firebase
        if dead_tokens:
            cleanup_invalid_fcm_tokens(dead_tokens)

        # -------------------------------------------------------------
        # 2. TARGET-SPECIFIC TOPIC DISPATCH
        # -------------------------------------------------------------
        # CRITICAL: Do NOT send course/sem-restricted notices to 'all' or 'student'!
        topics_to_send = set()

        # If explicit target topics provided
        if target_topics:
            for top in target_topics:
                clean_top = str(top).strip().lower().replace(' ', '_')
                if clean_top:
                    topics_to_send.add(clean_top)

        # Dynamic topic targeting based on course and semester
        clean_courses = [normalize_course_code(c) for c in (target_courses or []) if normalize_course_code(c)]
        clean_sems = [normalize_sem_code(s) for s in (target_semesters or []) if normalize_sem_code(s)]

        if clean_courses and clean_sems:
            # e.g., 'mca_sem3'
            for c in clean_courses:
                for s in clean_sems:
                    topics_to_send.add(f"{c}_{s}")
        elif clean_courses:
            # e.g., 'mca'
            for c in clean_courses:
                topics_to_send.add(c)
        elif target_role == 'student':
            # Notice targeted to all students
            topics_to_send.add('student')
        elif target_role == 'faculty':
            topics_to_send.add('faculty')
        elif target_role == 'all':
            topics_to_send.add('all')

        # Admin always receives official notices via 'admin' topic
        topics_to_send.add('admin')

        for topic_name in topics_to_send:
            try:
                topic_msg = messaging.Message(
                    notification=messaging.Notification(
                        title=notification_title,
                        body=notification_body,
                    ),
                    data=data_payload,
                    topic=topic_name,
                    android=android_config,
                )
                topic_resp = messaging.send(topic_msg, app=app)
                _safe_print(f'✅ FCM push notification sent to topic "{topic_name}": {topic_resp}')
            except Exception as topic_err:
                _safe_print(f'⚠️ Error sending to topic "{topic_name}": {topic_err}')

        return True

    except Exception as e:
        _safe_print(f'❌ Error in send_push_notification: {e}')
        return False


def send_notification_to_user(
    token: str,
    title: str,
    body: str,
    data: dict = None,
    priority: str = 'medium'
):
    """
    Send push notification to a specific device token
    
    Parameters:
    - token: FCM device token
    - title: Notification title
    - body: Notification body
    - data: Optional data payload
    - priority: Notification priority tag
    """
    app = get_firebase_app()
    if app is None:
        _safe_print("⚠️ Firebase not initialized. Skipping push notification to device.")
        return False

    try:
        from firebase_admin import messaging

        data_payload = {str(k): str(v) for k, v in (data or {}).items()}
        data_payload['priority'] = priority
        data_payload['channel_id'] = 'srimca_heads_up_channel'
        data_payload['visibility'] = 'public'
        data_payload['click_action'] = 'FLUTTER_NOTIFICATION_CLICK'

        # Collapse duplicate notifications in status bar and Firebase servers
        notif_id_val = data_payload.get('notification_id') or data_payload.get('notice_id') or abs(hash(title))
        notif_tag = f"srimca_{notif_id_val}"
        android_config = _get_android_config(priority=priority, collapse_key=notif_tag, tag=notif_tag)

        message = messaging.Message(
            notification=messaging.Notification(
                title=title,
                body=body,
            ),
            data=data_payload,
            token=token,
            android=android_config,
        )
        
        response = messaging.send(message, app=app)
        _safe_print(f'✅ FCM push notification sent to device token: {response}')
        return True
        
    except Exception as e:
        _safe_print(f'❌ Error sending push notification to device: {e}')
        # Clean up if token is invalid
        err_str = str(e).lower()
        if 'not-registered' in err_str or 'invalid-argument' in err_str or 'unregistered' in err_str:
            cleanup_invalid_fcm_tokens([token])
        return False
