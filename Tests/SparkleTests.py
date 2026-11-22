import base64
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
from sparkle import update_configuration


class SparkleConfigurationTests(unittest.TestCase):
    feed = 'https://downloads.example.org/suye/appcast.xml'
    public_key = base64.b64encode(bytes(range(32))).decode('ascii')

    def test_unconfigured_build_has_no_feed(self):
        self.assertEqual(update_configuration(None, None), {})

    def test_production_defaults(self):
        config = update_configuration(self.feed, self.public_key)
        self.assertEqual(config['SUFeedURL'], self.feed)
        self.assertEqual(config['SUPublicEDKey'], self.public_key)
        self.assertTrue(config['SURequireSignedFeed'])
        self.assertTrue(config['SUVerifyUpdateBeforeExtraction'])
        self.assertEqual(config['SUSignedFeedFailureExpirationInterval'], 0)
        self.assertTrue(config['SUEnableAutomaticChecks'])
        self.assertTrue(config['SUAllowsAutomaticUpdates'])
        self.assertFalse(config['SUAutomaticallyUpdate'])
        self.assertFalse(config['SUSendProfileInfo'])
        self.assertEqual(config['SUScheduledCheckInterval'], 86400)
        self.assertNotIn('NSAppTransportSecurity', config)

    def test_bad_or_partial_configuration_fails(self):
        for feed, key in ((None, self.public_key), (self.feed, None), (self.feed, 'bogus'),
                          (self.feed, '/w=='), ('https://', self.public_key),
                          ('https://name:password@example.org/feed', self.public_key),
                          ('https://example.org:wrong/feed', self.public_key),
                          ('https://example.org/feed#anchor', self.public_key)):
            with self.subTest(feed=feed, key=key), self.assertRaises(ValueError):
                update_configuration(feed, key)

    def test_http_is_limited_to_qa_on_loopback(self):
        loopback = 'http://127.0.0.1:8321/appcast.xml'
        with self.assertRaises(ValueError):
            update_configuration(loopback, self.public_key)
        with self.assertRaises(ValueError):
            update_configuration('http://localhost.example.org/appcast.xml', self.public_key, qa=True)
        with self.assertRaises(ValueError):
            update_configuration(None, None, qa=True)
        config = update_configuration(loopback, self.public_key, qa=True)
        self.assertEqual(config['NSAppTransportSecurity'], {'NSAllowsLocalNetworking': True})
        self.assertTrue(config['SURequireSignedFeed'])


if __name__ == '__main__':
    unittest.main()
