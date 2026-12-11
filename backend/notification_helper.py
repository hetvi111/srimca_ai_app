"""
Notification helper functions
Creates notifications for admin dashboard
Avoids circular imports by being independent of routes
"""

from database import get_collection, Collections
from datetime import datetime


def send_push_notification(title: str, message: str, target_role: str = 'all'):
    """
    Send push notification via FCM
    """
    try:
        from firebase import firebase_module
        # Try to import FCM from firebase module
        # This will fail gracefully if Firebase is not configured
        pass
    except ImportError:
        pass
    except Exception as e:
        print(f'Push notification error: {e}')


def create_notification(
    title: str, 
    message: str, 
    notification_type: str = 'info',
    target_role: str = 'all',  # 'all', 'student', 'faculty', 'admin'
    target_courses: list = None,  # List of courses for students (e.g., ['MCA', 'BCA'])
    target_semesters: list = None,  # List of semesters for students (e.g., ['1st', 'sem3'])
    priority: str = 'medium',  # 'emergency', 'high', 'medium', 'low'
    sender_role: str = 'admin',  # 'admin', 'faculty'
    sender_id: str = None,
    sender_name: str = None,
    related_id: str = None,  # ID of related entity (notice, assignment, etc.)
    related_type: str = None,  # 'notice', 'assignment', 'material', 'event'
    send_push: bool = True  # Whether to send push notification
):
    """
    Create a new notification in the database with role & course/semester targeting
    
    Parameters:
    - title: Notification title
    - message: Notification message
    - notification_type: Type of notification ('notice', 'event', 'assignment', 'upload', 'user_register', 'user_login', 'system')
    - target_role: Target role ('all', 'student', 'faculty', 'admin')
    - target_courses: List of courses for students (e.g., ['MCA', 'BCA'])
    - target_semesters: List of semesters for students (e.g., ['1st', 'sem3'])
    - priority: Notification priority ('emergency', 'high', 'medium', 'low')
    - sender_role: Role of sender ('admin', 'faculty')
    - sender_id: ID of sender
    - sender_name: Name of sender
    - related_id: ID of related entity
    - related_type: Type of related entity ('notice', 'assignment', 'material', 'event')
    """
    try:
        notifications = get_collection(Collections.NOTIFICATIONS)
        
        notification_doc = {
            'title': title,
            'message': message,
            'type': notification_type,
            'target_role': target_role,
            'target_courses': target_courses or [],
            'target_semesters': target_semesters or [],
            'priority': priority,
            'sender_role': sender_role,
            'sender_id': sender_id,
            'sender_name': sender_name,
            'related_id': related_id,
            'related_type': related_type,
            'is_read': False,
            'created_at': datetime.utcnow()
        }
        
        result = notifications.insert_one(notification_doc)
        notification_id = str(result.inserted_id)
        
        # Build dynamic target topics list
        target_topics = []
        if target_courses:
            for course in target_courses:
                course_clean = str(course).strip().lower().replace(' ', '_')
                target_topics.append(course_clean)
                if target_semesters:
                    for sem in target_semesters:
                        sem_clean = str(sem).strip().lower().replace(' ', '')
                        target_topics.append(f"{course_clean}_{sem_clean}")

        # Send push notification if enabled
        if send_push:
            try:
                # Import from firebase module in same directory
                import firebase as firebase_module
                if hasattr(firebase_module, 'send_push_notification'):
                    data_payload = {
                        'notification_id': notification_id,
                        'notice_id': related_id or '',
                        'type': notification_type,
                        'category': notification_type,
                        'target_role': target_role,
                        'route': related_type or notification_type or 'notice',
                        'related_type': related_type or 'notice',
                        'related_id': related_id or '',
                        'priority': priority,
                        'channel_id': 'srimca_heads_up_channel',
                        'visibility': 'public',
                    }
                    firebase_module.send_push_notification(
                        title=title,
                        body=message,
                        target_role=target_role,
                        target_topics=target_topics,
                        priority=priority,
                        data=data_payload,
                        target_courses=target_courses,
                        target_semesters=target_semesters
                    )
            except (ImportError, Exception) as e:
                # Firebase not configured or error, skip push silently
                print(f"⚠️ Push notification dispatch warning: {e}")
        
        return notification_id
    except Exception as e:
        print(f"Error creating notification: {e}")
        return None


def get_notifications_for_user(
    user_role: str,
    user_id: str,
    user_courses: list = None,
    user_semesters: list = None,
    notification_type: str = None
):
    """
    Get notifications filtered by user role, courses, semesters, and notification type.
    Note: For 'admin', ALL notifications across the entire system are returned.
    
    Parameters:
    - user_role: Role of the user ('student', 'faculty', 'admin')
    - user_id: ID of the user
    - user_courses: List of courses the student is enrolled in
    - user_semesters: List of semesters the student is in
    - notification_type: Optional type filter ('exam', 'notice', 'event', 'assignment')
    
    Returns:
    - List of notifications visible to this user
    """
    try:
        notifications = get_collection(Collections.NOTIFICATIONS)
        
        # Rule: Admin sees ALL notifications across the whole institution!
        if user_role == 'admin':
            final_query = {}
        else:
            # Build query based on targeting rules
            queries = []
            
            # Rule 1: Notifications for 'all' are visible to everyone
            queries.append({'target_role': 'all'})
            
            # Rule 2: Role-specific notifications
            if user_role == 'faculty':
                # Faculty sees notifications targeted to faculty or all
                queries.append({'target_role': 'faculty'})
            elif user_role == 'student':
                # Normalize user course and semester lists for matching
                norm_courses = [str(c).strip() for c in (user_courses or []) if str(c).strip()]
                norm_sems = [str(s).strip() for s in (user_semesters or []) if str(s).strip()]
                # Also include variations (e.g. '3', 'sem3', 'Semester 3')
                all_sem_variants = set(norm_sems)
                for s in norm_sems:
                    digits = ''.join(c for c in s if c.isdigit())
                    if digits:
                        all_sem_variants.add(digits)
                        all_sem_variants.add(f"sem{digits}")
                        all_sem_variants.add(f"Semester {digits}")
                        all_sem_variants.add(f"Sem {digits}")

                course_condition = {
                    '$or': [
                        {'target_courses': {'$size': 0}},
                        {'target_courses': {'$exists': False}},
                        {'target_courses': None},
                        {'target_courses': {'$in': norm_courses}}
                    ]
                }
                semester_condition = {
                    '$or': [
                        {'target_semesters': {'$size': 0}},
                        {'target_semesters': {'$exists': False}},
                        {'target_semesters': None},
                        {'target_semesters': {'$in': list(all_sem_variants)}}
                    ]
                }
                student_query = {
                    'target_role': 'student',
                    '$and': [course_condition, semester_condition]
                }
                queries.append(student_query)
            
            # Combine queries with OR
            if queries:
                final_query = {'$or': queries}
            else:
                final_query = {}

        # Apply notification type filter if provided
        if notification_type:
            if final_query:
                final_query = {'$and': [final_query, {'type': notification_type}]}
            else:
                final_query = {'type': notification_type}
        
        # Get notifications sorted by date (newest first)
        notification_list = list(notifications.find(final_query).sort('created_at', -1))
        
        # Convert ObjectId and datetime to string
        for notif in notification_list:
            notif['_id'] = str(notif['_id'])
            if 'created_at' in notif and hasattr(notif['created_at'], 'isoformat'):
                notif['created_at'] = notif['created_at'].isoformat()
        
        return notification_list
    except Exception as e:
        print(f"Error getting notifications for user: {e}")
        return []

