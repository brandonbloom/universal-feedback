package org.ufb;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import org.junit.Test;
import static org.junit.Assert.*;

public class InteropTest {
    @Test public void javaCaller() throws Exception {
        Draft draft = new Draft("Synthetic");
        draft.setApp("Sample");
        assertTrue(draft.remove(draft.attach("a", "text/plain", new byte[]{1})));
        Report report = draft.review();
        report.writeTo(new ByteArrayOutputStream());
        Client client = new Client((method, path, type, body) -> {
            assertEquals("POST", method);
            assertEquals("application/json", type);
            if (path.endsWith("/notes")) return new Response(200, body);
            assertEquals("/ufb/submissions", path);
            assertEquals(report.getManifest(), new String(body, StandardCharsets.UTF_8));
            String receipt = "{\"id\":\"" + report.getId() + "\",\"received\":\"2026-12-20T00:00:00+00:00\"}";
            return new Response(200, receipt.getBytes(StandardCharsets.UTF_8));
        });
        Receipt receipt = client.submit(report);
        assertEquals(report.getId(), receipt.getId());
        client.resume(report);
        client.append(receipt.getId(), new Note("Another detail"));
    }
}
