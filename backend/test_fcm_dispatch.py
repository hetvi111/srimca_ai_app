"""
FCM Push Notification Dispatch & Targeting Unit Tests
"""

import unittest
import sys
import os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from firebase import normalize_sem_code, normalize_course_code, _get_android_config
from app import create_app


class TestFCMPushNotification(unittest.TestCase):

    def setUp(self):
        self.app = create_app('testing')
        self.client = self.app.test_client()

    def test_semester_normalization(self):
        self.assertEqual(normalize_sem_code('Semester 3'), 'sem3')
        self.assertEqual(normalize_sem_code('Sem 3'), 'sem3')
        self.assertEqual(normalize_sem_code('3rd'), 'sem3')
        self.assertEqual(normalize_sem_code('3'), 'sem3')
        self.assertEqual(normalize_sem_code(''), '')

    def test_course_normalization(self):
        self.assertEqual(normalize_course_code('MCA'), 'mca')
        self.assertEqual(normalize_course_code('Integrated MCA'), 'integrated_mca')
        self.assertEqual(normalize_course_code('BCA'), 'bca')
        self.assertEqual(normalize_course_code(''), '')

    def test_android_config_tag_and_collapse_key(self):
        cfg = _get_android_config(priority='high', collapse_key='test_key_1', tag='test_tag_1')
        self.assertIsNotNone(cfg)
        self.assertEqual(cfg.priority, 'high')
        self.assertEqual(cfg.collapse_key, 'test_key_1')
        self.assertEqual(cfg.notification.tag, 'test_tag_1')
        self.assertEqual(cfg.notification.channel_id, 'srimca_heads_up_channel')
        self.assertEqual(cfg.notification.visibility, 'public')

    def test_api_test_push_endpoint(self):
        res = self.client.post('/api/notifications/test-push', json={
            'title': 'Unit Test Notice',
            'body': 'Unit testing notification pipeline',
            'target_role': 'admin'
        })
        self.assertEqual(res.status_code, 200)
        json_data = res.get_json()
        self.assertTrue(json_data.get('sent'))


if __name__ == '__main__':
    unittest.main()

