package com.example.piliplus.nostalgia;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.security.DigestOutputStream;
import java.security.MessageDigest;
import java.util.Objects;

final class ArchiveCheck {
    interface Open<T> { T open() throws IOException; }
    interface Writer { void write(OutputStream stream) throws Exception; }

    static void writeAndVerify(Open<OutputStream> output, Open<InputStream> input, Writer writer)
            throws Exception {
        MessageDigest sha = MessageDigest.getInstance("SHA-256");
        try (OutputStream out = new DigestOutputStream(Objects.requireNonNull(output.open()), sha)) {
            writer.write(out);
        }
        byte[] expected = sha.digest();
        try (InputStream in = Objects.requireNonNull(input.open())) {
            byte[] buffer = new byte[65536];
            for (int n; (n = in.read(buffer)) != -1; ) sha.update(buffer, 0, n);
        }
        if (!MessageDigest.isEqual(expected, sha.digest())) throw new IOException("归档或数据库操作未完成");
    }
}
