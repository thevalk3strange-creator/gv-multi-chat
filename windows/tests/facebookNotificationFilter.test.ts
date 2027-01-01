import { describe, expect, it } from 'vitest';
import {
  allowsUnreadSummaryFallback,
  extractMessengerSenderAndBody,
  isFacebookNonMessageContent,
  shouldAllowFacebookOrMessengerNotification
} from '../src/shared/facebookNotificationFilter';

describe('facebookNotificationFilter', () => {
  it('blocks Create story / Facebook / Duc Anh and other Facebook non-message alerts', () => {
    expect(
      shouldAllowFacebookOrMessengerNotification({
        template: 'facebook',
        accountName: 'Facebook',
        title: 'Create story',
        body: 'Duc Anh',
        currentUrl: 'https://www.facebook.com/'
      })
    ).toBe(false);

    expect(isFacebookNonMessageContent('Create story', 'Duc Anh')).toBe(true);
    expect(isFacebookNonMessageContent('Facebook', 'Duc Anh vừa thêm vào tin của họ')).toBe(true);
    expect(isFacebookNonMessageContent('Facebook', 'Minh Anh đã thích bài viết của bạn')).toBe(true);
    expect(isFacebookNonMessageContent('Facebook', 'Lan commented on your post')).toBe(true);
    expect(isFacebookNonMessageContent('Facebook', 'Suggested for you')).toBe(true);

    expect(allowsUnreadSummaryFallback('facebook')).toBe(false);
    expect(allowsUnreadSummaryFallback('messenger')).toBe(false);
    expect(allowsUnreadSummaryFallback('zalo')).toBe(true);
  });

  it('extracts real sender + message content and blocks generic facebook unread placeholders', () => {
    const extracted = extractMessengerSenderAndBody(
      'Messenger',
      'Phúc Vinh: Anh ơi kiểm tra giúp em đơn 1952 nhé',
      'Messenger'
    );
    expect(extracted.sender).toBe('Phúc Vinh');
    expect(extracted.body).toBe('Anh ơi kiểm tra giúp em đơn 1952 nhé');
    expect(extracted.didUnwrapSender).toBe(true);

    expect(
      shouldAllowFacebookOrMessengerNotification({
        template: 'messenger',
        accountName: 'Messenger',
        title: 'Messenger',
        body: 'Phúc Vinh: Anh ơi kiểm tra giúp em đơn 1952 nhé',
        currentUrl: 'https://www.messenger.com/t/998877/'
      })
    ).toBe(true);

    expect(
      shouldAllowFacebookOrMessengerNotification({
        template: 'facebook',
        accountName: 'Facebook',
        title: 'Facebook',
        body: 'facebook unread',
        currentUrl: 'https://www.facebook.com/'
      })
    ).toBe(false);
  });
});
