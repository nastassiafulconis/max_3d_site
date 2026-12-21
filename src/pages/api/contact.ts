import type { NextApiRequest, NextApiResponse } from 'next';
import nodemailer from 'nodemailer';

const LIMITS = { name: 200, email: 254, message: 10000 } as const;

function escapeHtml(value: string): string {
    return value
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

export default async function handler(
    req: NextApiRequest,
    res: NextApiResponse
) {
    if (req.method !== 'POST') {
        return res.status(405).json({ message: 'Method not allowed' });
    }

    const { name, email, message } = req.body ?? {};

    if (
        typeof name !== 'string' || name.trim() === '' || name.length > LIMITS.name ||
        typeof email !== 'string' || email.length > LIMITS.email || !/^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$/.test(email) ||
        typeof message !== 'string' || message.trim() === '' || message.length > LIMITS.message
    ) {
        return res.status(400).json({ message: 'Invalid form data' });
    }

    // Single line, so the name can't add lines to the subject header.
    const safeName = name.replace(/[\r\n]+/g, ' ').trim();

    const transporter = nodemailer.createTransport({
        host: "smtp.gmail.com",
        port: 465,
        secure: true,
        auth: {
            user: process.env.SMTP_USER,
            pass: process.env.SMTP_PASSWORD,
        },
    });

    try {
        await transporter.sendMail({
            // Gmail only sends as the signed-in account; replyTo makes "Reply" go to the visitor.
            from: process.env.SMTP_USER,
            replyTo: email,
            to: process.env.SMTP_USER,
            subject: `New Contact Form Message from ${safeName}`,
            text: `Name: ${safeName}\nEmail: ${email}\nMessage:\n${message}`,
            html: `
                <h3>New Contact Form Message</h3>
                <p><strong>Name:</strong> ${escapeHtml(safeName)}</p>
                <p><strong>Email:</strong> ${escapeHtml(email)}</p>
                <p><strong>Message:</strong></p>
                <p style="white-space: pre-wrap">${escapeHtml(message)}</p>
            `,
        });

        res.status(200).json({ message: 'Email sent successfully' });
    } catch (error) {
        console.log('Error sending email:', error);
        res.status(500).json({ message: 'Error sending email' });
    }
}
